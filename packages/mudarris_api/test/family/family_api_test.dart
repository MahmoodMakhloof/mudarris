import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

import '../support/doc_json.dart';

const etag = '"f1.abcdefghijklmnopqrstuv"';

http.Response json(Object body, {int status = 200, Map<String, String>? h}) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...?h},
    );

(FamilyApi, List<http.Request>) make(
  http.Response Function(http.Request) handler, {
  String base = 'https://mudarris.online/api',
  bool? release,
}) {
  final seen = <http.Request>[];
  final client = MockClient((r) async {
    seen.add(r);
    return handler(r);
  });
  final api = FamilyApi(
    ApiClient(baseUrl: Uri.parse(base), http: client),
    isRelease: release,
  );
  return (api, seen);
}

void main() {
  test('the base path is appended: the server sees /api/family/home', () async {
    final (api, seen) = make((_) => json({'a': 1}, h: {'etag': etag}));
    final r = await api.get('tok', '/family/home');
    expect(
      seen.single.url.toString(),
      'https://mudarris.online/api/family/home',
    );
    expect(seen.single.headers['authorization'], 'Family tok');
    expect(r.status, 200);
    expect(r.etag, etag, reason: 'quotes included, byte for byte');
    expect(r.body, {'a': 1});
  });

  test(
    'a 304 returns body null, no throw, and carried the exact If-None-Match',
    () async {
      final (api, seen) = make(
        (_) => http.Response('', 304, headers: {'etag': etag}),
      );
      final r = await api.get('tok', '/family/money', ifNoneMatch: etag);
      expect(seen.single.headers['if-none-match'], etag);
      expect(r.status, 304);
      expect(r.body, isNull);
      expect(r.etag, isNull, reason: 'the ETag is taken only from a 200');
      expect(r.notModified, isTrue);
    },
  );

  test('get refuses a path outside /family/', () async {
    final (api, seen) = make((_) => json({}));
    await expectLater(api.get('tok', '/students'), throwsArgumentError);
    await expectLater(api.get('tok', 'family/home'), throwsArgumentError);
    expect(seen, isEmpty);
  });

  test('query is passed through', () async {
    final (api, seen) = make((_) => json({}));
    await api.get('tok', '/family/attendance', query: {'month': '2026-12'});
    expect(seen.single.url.query, 'month=2026-12');
  });

  test('the consent: asked, given to the text that was read', () async {
    final (api, seen) = make(
      (r) => r.method == 'GET'
          ? json({
              'consent': {
                'version': 3,
                'text': 'نص',
                'status': 'none',
                'at': null,
                'source': null,
                'guardianName': null,
              },
            })
          : json({
              'status': 'given',
              'at': '2026-12-24T05:00:00.000Z',
              'source': 'family_app',
              'guardianName': 'طارق حسن',
            }),
    );
    final ask = (await api.consent('tok'))!;
    expect((ask.version, ask.text), (3, 'نص'));
    expect(ask.state.status, ConsentStatus.none);
    final given = await api.giveConsent(
      'tok',
      version: ask.version,
      guardianName: 'طارق حسن',
    );
    expect(given.status, ConsentStatus.given);
    expect(given.source, ConsentSource.familyApp);
    expect(seen.last.headers['authorization'], 'Family tok');
    expect(jsonDecode(seen.last.body), {
      'version': 3,
      'guardianName': 'طارق حسن',
    });
  });

  test('no consent while nobody is asked', () async {
    final (api, _) = make((_) => json({'consent': null}));
    expect(await api.consent('tok'), isNull);
  });

  test('a 401 throws once and is never retried', () async {
    final (api, seen) = make(
      (_) => json({
        'error': {'code': 'unauthorized', 'message': 'Invalid device token'},
      }, status: 401),
    );
    await expectLater(
      api.get('tok', '/family/me'),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
    );
    expect(seen, hasLength(1));
  });

  test('redeem sends the code as typed and no Authorization header', () async {
    final doc = docJsonMap('FAMILY_API.md', '## POST /family/redeem');
    final (api, seen) = make((_) => json(doc));
    final r = await api.redeem(' abcd-١٢٣٤ ', deviceName: 'Phone');
    expect(jsonDecode(seen.single.body), {
      'code': ' abcd-١٢٣٤ ',
      'deviceName': 'Phone',
    });
    expect(seen.single.headers.containsKey('authorization'), isFalse);
    expect(seen.single.url.path, '/api/family/redeem');
    expect(r.scope, FamilyScope.parent);
    expect(r.deviceToken, isNotEmpty);
  });

  test(
    'push token, prefs and seen use the right verbs, bodies and headers',
    () async {
      final (api, seen) = make((r) {
        if (r.url.path.endsWith('notification-preferences')) {
          return json({
            'mutedKinds': ['homework'],
            'available': ['homework', 'payment_recorded', 'brand_new_kind'],
          });
        }
        return http.Response('', 204);
      });
      await api.pushToken('tok', 'fcm-1');
      await api.deletePushToken('tok');
      await api.seen('tok', 'n-1');
      final p = await api.setPrefs('tok', [FamilyNotificationKind.homework]);
      final g = await api.prefs('tok');

      expect(seen.map((r) => '${r.method} ${r.url.path}'), [
        'PUT /api/family/push-token',
        'DELETE /api/family/push-token',
        'POST /api/family/notifications/seen',
        'PUT /api/family/notification-preferences',
        'GET /api/family/notification-preferences',
      ]);
      expect(jsonDecode(seen[0].body), {'token': 'fcm-1'});
      expect(jsonDecode(seen[2].body), {'upTo': 'n-1'});
      expect(jsonDecode(seen[3].body), {
        'mutedKinds': ['homework'],
      });
      expect(
        seen.every((r) => r.headers['authorization'] == 'Family tok'),
        isTrue,
      );
      expect(p.mutedKinds, [FamilyNotificationKind.homework]);
      expect(g.available.last, FamilyNotificationKind.unknown);
      await expectLater(
        api.setPrefs('tok', [FamilyNotificationKind.unknown]),
        throwsArgumentError,
      );
    },
  );

  test('lanCredentials hits the new route', () async {
    final doc = docJsonMap(
      'FAMILY_API.md',
      '## GET /family/exam-lan/credentials',
    );
    final (api, seen) = make((_) => json(doc));
    final c = await api.lanCredentials('tok');
    expect(seen.single.url.path, '/api/family/exam-lan/credentials');
    expect(c.tickets, hasLength(2));
    expect(c.tickets.first.version, 2);
    expect(c.toString(), isNot(contains('ticket')));
    final hex = 'a1' * 32;
    final t = LanTicket.fromJson({'version': 1, 'ticket': hex});
    expect(t.toString(), isNot(matches(RegExp(r'[0-9a-f]{64}'))));
    expect('${[t]}', isNot(contains(hex)));
    expect('${c.tickets}', isNot(contains(c.tickets.first.ticket)));
  });

  test('release refuses a non-https base; debug and https are fine', () {
    expect(
      () => make((_) => json({}), base: 'http://10.0.0.2/api', release: true),
      throwsStateError,
    );
    expect(
      () => make((_) => json({}), base: 'http://10.0.0.2/api', release: false),
      returnsNormally,
    );
    expect(() => make((_) => json({}), release: true), returnsNormally);
  });

  group('models are forward compatible', () {
    final home = docJsonMap('FAMILY_API.md', '## GET /family/home');

    test('unknown enum values map to unknown; unknown fields are ignored', () {
      final j = jsonDecode(jsonEncode(home)) as Map<String, dynamic>;
      j['brandNew'] = 1;
      (j['attendance']['lastDays'] as List)[0]['status'] = 'excused';
      j['money']['currentInvoice']['status'] = 'frozen';
      j['teacher']['honorific'] = 'doctor';
      j['latestExam']['status'] = 'moderated';
      final h = ParentHome.fromJson(j);
      expect(
        h.attendance.lastDays.single.status,
        FamilyAttendanceStatus.unknown,
      );
      expect(h.attendance.lastDays.single.statusRaw, 'excused');
      expect(h.money.currentInvoice!.status, FamilyInvoiceStatus.unknown);
      expect(h.money.currentInvoice!.statusRaw, 'frozen');
      expect(h.teacher.honorific, FamilyHonorific.unknown);
      expect(h.latestExam!.status, FamilyExamResultStatus.unknown);
      expect(
        FamilyMe.fromJson({
          'scope': 'guardian',
          'student': {'id': 'a', 'name': 'b'},
          'tenant': {'id': 'c', 'displayName': 'd'},
        }).scope,
        FamilyScope.unknown,
      );
    });

    test('what is paid ahead says how many classes it covers, or nothing', () {
      Map<String, dynamic> copyOf(Object v) =>
          jsonDecode(jsonEncode(v)) as Map<String, dynamic>;
      final h = copyOf(home);
      expect(ParentHome.fromJson(h).money.classesLeft, isNull);
      h['money']['classesLeft'] = 5;
      expect(ParentHome.fromJson(h).money.classesLeft, 5);
      final m = copyOf(docJsonMap('FAMILY_API.md', '## GET /family/money'));
      expect(MoneyView.fromJson(m).classesLeft, isNull);
      expect(MoneyView.fromJson(m..['classesLeft'] = 0).classesLeft, 0);
      // A server that does not know it yet.
      expect(MoneyView.fromJson(m..remove('classesLeft')).classesLeft, isNull);
    });

    test('a student home without money decodes; its type has no money', () {
      final j = jsonDecode(jsonEncode(home)) as Map<String, dynamic>
        ..remove('money')
        ..['scope'] = 'student'
        ..['subscription'] = {'state': 'none', 'month': null};
      final s = StudentHome.fromJson(j);
      expect(s.subscription.state, FamilySubscriptionState.none);
      expect(s.subscription.month, isNull);
    });

    test('a null-percent essay_pending exam decodes', () {
      final e = ExamSummary.fromJson({
        'examId': 'x',
        'title': 't',
        'status': 'essay_pending',
        'score': null,
        'totalMarks': null,
        'percent': null,
      });
      expect(e.status, FamilyExamResultStatus.essayPending);
      expect(e.score, isNull);
      expect(e.percent, isNull);
    });
  });

  test('inviteLink GETs /family/invite-link with the Family header', () async {
    final (api, seen) = make(
      (_) => json({
        'text': 'جرّب مدرِس: https://x/join?ref=ab',
        'url': 'https://x/join?ref=ab',
      }),
    );
    final l = await api.inviteLink('tok');
    expect(seen.single.method, 'GET');
    expect(seen.single.url.path, '/api/family/invite-link');
    expect(seen.single.headers['authorization'], 'Family tok');
    expect(l.url, 'https://x/join?ref=ab');
    expect(l.text, contains(l.url));
  });
}
