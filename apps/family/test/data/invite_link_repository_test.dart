import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/core/url_opener.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/etag_cache.dart';
import 'package:mudarris_family/data/invite_link_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../support/ffi_db_opener.dart';

const _text =
    'عايز تجرّب مدرّس؟ سجّل من هنا https://mudarris.online/join?ref=fam_abc';
const _body = {
  'text': _text,
  'url': 'https://mudarris.online/join?ref=fam_abc',
};

void main() {
  late Database db;
  late FakeFamilyApi fake;
  late KeyringStore keyring;
  late KeyEntry entry;
  late FamilyApi api;

  FamilyApi apiWith(http.Client c) => FamilyApi(
    ApiClient(baseUrl: Uri.parse('https://mudarris.online/api'), http: c),
  );

  setUp(() async {
    db = await FfiDbOpener().open();
    fake = FakeFamilyApi();
    api = apiWith(fake.client);
    keyring = KeyringStore(db, FakeSecureKv());
    final code = fake.issueCode(
      FamilyScope.parent,
      bodies: {'/family/invite-link': _body},
    );
    entry = await keyring.add(await api.redeem(code), code);
  });
  tearDown(() => db.close());

  InviteLinkRepository repo(FamilyApi a) =>
      InviteLinkRepository(api: a, keyring: keyring, cache: EtagCache(db));

  int calls() =>
      fake.requests.where((r) => r.path == '/family/invite-link').length;

  test('fetches once, then serves from memory', () async {
    final r = repo(api);
    expect((await r.get(entry.entryId)).text, _text);
    expect((await r.get(entry.entryId)).url, _body['url']);
    expect(calls(), 1);
  });

  test('offline with a cached link works in a new session', () async {
    await repo(api).get(entry.entryId);
    final offline = apiWith(
      MockClient((_) async => throw http.ClientException('offline')),
    );
    final link = await repo(offline).get(entry.entryId);
    expect(link.text, _text);
  });

  test('offline without a cache throws InviteLinkUnavailable', () async {
    final offline = apiWith(
      MockClient((_) async => throw http.ClientException('offline')),
    );
    await expectLater(
      repo(offline).get(entry.entryId),
      throwsA(isA<InviteLinkUnavailable>()),
    );
  });

  test('a 404 forgets the cached link', () async {
    await repo(api).get(entry.entryId);
    fake.force('/family/invite-link', 404);
    await expectLater(
      repo(api).get(entry.entryId),
      throwsA(isA<InviteLinkUnavailable>()),
    );
    expect(
      await EtagCache(db).read(entry.entryId, '/family/invite-link'),
      isNull,
    );
  });

  test('whatsAppShareUri percent-encodes the Arabic text', () {
    final u = whatsAppShareUri(_text);
    expect(u.toString(), startsWith('https://wa.me/?text=%D8%B9'));
    expect(u.toString(), isNot(contains(' ')));
    expect(u.toString(), isNot(contains('+')));
    expect(u.queryParameters['text'], _text);
    expect(u.toString(), contains('mudarris.online%2Fjoin%3Fref%3Dfam_'));
  });
}
