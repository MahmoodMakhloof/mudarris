import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:test/test.dart';

void main() {
  late FakeFamilyApi fake;
  late FamilyApi api;

  setUp(() {
    fake = FakeFamilyApi();
    api = FamilyApi(
      ApiClient(baseUrl: fake.baseUrl, http: fake.client),
      isRelease: false,
    );
  });

  Future<String> redeem(String code) async =>
      (await api.redeem(code)).deviceToken;

  test(
    'ETag equals the server formula, quotes included, and 304 works',
    () async {
      final code = fake.issueCode(FamilyScope.parent);
      fake.setBody('/family/home', FamilyScope.parent, {'b': 1, 'a': 2});
      final t = await redeem(code);
      final r = await api.get(t, '/family/home');
      final h = sha256.convert(utf8.encode('f1|parent|{"a":2,"b":1}'));
      final want =
          '"f1.${base64Url.encode(h.bytes).replaceAll('=', '').substring(0, 22)}"';
      expect(r.etag, want);
      expect(r.etag!.startsWith('"') && r.etag!.endsWith('"'), isTrue);
      final again = await api.get(t, '/family/home', ifNoneMatch: want);
      expect(again.status, 304);
      expect(again.etag, isNull);
      expect(fake.requests.last.ifNoneMatch, want);
    },
  );

  test(
    'after rotate the old token gets 401, even with a matching ETag',
    () async {
      final code = fake.issueCode(FamilyScope.parent);
      final t = await redeem(code);
      final etag = (await api.get(t, '/family/home')).etag;
      fake.rotate(code);
      expect(
        () => api.get(t, '/family/home', ifNoneMatch: etag),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
      );
      await expectLater(
        redeem(code),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'invalid_code'),
        ),
      );
    },
  );

  test(
    'student on money is 403, force gives 429, lan credentials served',
    () async {
      final t = await redeem(fake.issueCode(FamilyScope.student));
      await expectLater(
        api.get(t, '/family/money'),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'forbidden_scope'),
        ),
      );
      fake.force('/family/home', 429);
      await expectLater(
        api.get(t, '/family/home'),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 429)),
      );
      final lan = await api.lanCredentials(t);
      expect(lan.tickets.single.ticket, hasLength(64));
      expect(lan.challenges, hasLength(10));
    },
  );

  test('PUT notification-preferences stores the list; GET and the request body show it',
      () async {
    final code = fake.issueCode(FamilyScope.student);
    final t = await redeem(code);
    final first = await api.prefs(t);
    expect(first.mutedKinds, isEmpty);
    expect(
      first.available,
      isNot(contains(FamilyNotificationKind.paymentRecorded)),
    );
    final put = await api.setPrefs(t, [FamilyNotificationKind.homework]);
    expect(put.mutedKinds, [FamilyNotificationKind.homework]);
    expect(fake.requests.last.body, '{"mutedKinds":["homework"]}');
    final again = await api.get(t, '/family/notification-preferences');
    expect(again.body!['mutedKinds'], ['homework']);
  });

  test('POST seen records its body and answers 204', () async {
    final code = fake.issueCode(FamilyScope.parent);
    final t = await redeem(code);
    await api.seen(t, 'n-1');
    expect(fake.requests.last.method, 'POST');
    expect(fake.requests.last.body, '{"upTo":"n-1"}');
  });
}
