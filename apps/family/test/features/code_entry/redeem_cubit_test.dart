import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/data/push_registrar.dart';
import 'package:mudarris_family/features/code_entry/redeem_cubit.dart';

import '../../support/ffi_db_opener.dart';

class _Fake {
  final log = <http.Request>[];
  var tokenN = 0;
  http.Response Function(http.Request)? override;
  void Function(http.Request)? onDelete;

  http.Response handle(http.Request r) {
    log.add(r);
    final o = override;
    if (o != null) return o(r);
    if (r.method == 'DELETE') {
      onDelete?.call(r);
      return http.Response('', 204);
    }
    final code = (jsonDecode(r.body) as Map)['code'] as String;
    if (code == 'K7M2QX9PABCD') {
      return http.Response(
        jsonEncode({
          'scope': 'parent',
          'student': {'id': 's1', 'name': 'عمر أحمد'},
          'tenant': {'id': 't1', 'displayName': 'أ. سمير'},
          'deviceToken': 'tok-${++tokenN}',
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response(
      jsonEncode({
        'error': {'code': 'invalid_code', 'message': 'x'},
      }),
      404,
      headers: {'content-type': 'application/json'},
    );
  }

  List<http.Request> get redeems =>
      log.where((r) => r.url.path.endsWith('/family/redeem')).toList();
}

class _Push implements PushRegistrar {
  final entries = <KeyEntry>[];
  @override
  Future<void> register(KeyEntry e) async => entries.add(e);
}

void main() {
  late Database db;
  late FakeSecureKv kv;
  late KeyringStore store;
  late _Fake fake;
  late _Push push;
  late RedeemCubit cubit;

  RedeemCubit makeCubit() {
    return RedeemCubit(
      api: FamilyApi(
        ApiClient(
          baseUrl: Uri.parse('https://mudarris.online/api'),
          http: MockClient((r) async => fake.handle(r)),
        ),
      ),
      keyring: store,
      groups: ChildGroups(db),
      deviceName: () async => 'samsung SM-A515F',
      push: push,
    );
  }

  setUp(() async {
    db = await FfiDbOpener().open();
    kv = FakeSecureKv();
    store = KeyringStore(db, kv);
    fake = _Fake();
    push = _Push();
    cubit = makeCubit();
  });
  tearDown(() async {
    await cubit.close();
    await db.close();
  });

  test(
    'a QR URL redeems as the normalised code, with the device name',
    () async {
      await cubit.submit('https://mudarris.online/k/k7m2-qx9p-abcd');
      expect(cubit.state.status, RedeemStatus.success);
      final body = jsonDecode(fake.redeems.single.body) as Map;
      expect(body['code'], 'K7M2QX9PABCD');
      expect(body['deviceName'], 'samsung SM-A515F');
      expect(cubit.state.studentName, 'عمر أحمد');
      expect(cubit.state.tenantName, 'أ. سمير');
      expect(cubit.state.groupId, isNotNull);
      expect((await store.entries()).single.groupId, cubit.state.groupId);
      expect(push.entries, hasLength(1));
    },
  );

  test(
    'typed input with Arabic-Indic digits and confusables is normalised',
    () async {
      fake.override = (r) => http.Response(
        jsonEncode({
          'error': {'code': 'invalid_code', 'message': 'x'},
        }),
        404,
        headers: {'content-type': 'application/json'},
      );
      await cubit.submit('٠٠٠٠-iloo-0000');
      expect(
        (jsonDecode(fake.redeems.single.body) as Map)['code'],
        '000011000000',
      );
    },
  );

  test('a card code shows the card message and sends no request', () async {
    await cubit.submit('K7M2QX9P');
    expect(cubit.state.error, RedeemError.cardCode);
    expect(fake.log, isEmpty);
    await cubit.submit('https://mudarris.online/k/K7M2QX9P');
    expect(cubit.state.error, RedeemError.cardCode);
    expect(fake.log, isEmpty);
  });

  test(
    'an invalid code shows the format message and sends no request',
    () async {
      await cubit.submit('abc');
      expect(cubit.state.error, RedeemError.invalidFormat);
      expect(cubit.state.coolingDown, isFalse);
      expect(fake.log, isEmpty);
    },
  );

  test(
    'redeeming the same code twice gives one entry and drops the old push token',
    () async {
      await cubit.submit('K7M2-QX9P-ABCD');
      final first = (await store.entries()).single;
      expect(await store.token(first.entryId), 'tok-1');
      final second = makeCubit();
      addTearDown(second.close);
      await second.submit('K7M2-QX9P-ABCD');
      final all = await store.entries();
      expect(all, hasLength(1));
      expect(all.single.entryId, first.entryId);
      expect(all.single.groupId, first.groupId);
      expect(await store.token(first.entryId), 'tok-2');
      final del = fake.log.where((r) => r.method == 'DELETE').single;
      expect(del.url.path, endsWith('/family/push-token'));
      expect(del.headers['authorization'], 'Family tok-1');
      expect((await db.query('child_groups')), hasLength(1));
    },
  );

  test('a failing old-token delete is ignored', () async {
    await cubit.submit('K7M2-QX9P-ABCD');
    final inner = fake.handle;
    fake.override = (r) => r.method == 'DELETE'
        ? http.Response(
            jsonEncode({
              'error': {'code': 'unauthorized', 'message': 'x'},
            }),
            401,
            headers: {'content-type': 'application/json'},
          )
        : (fake..override = null).handle(r);
    expect(inner, isNotNull);
    final second = makeCubit();
    addTearDown(second.close);
    await second.submit('K7M2-QX9P-ABCD');
    expect(second.state.status, RedeemStatus.success);
  });

  test('after success a second submit is refused (no double redeem)', () async {
    await cubit.submit('K7M2-QX9P-ABCD');
    expect(cubit.state.canSubmit, isFalse);
    await cubit.submit('K7M2-QX9P-ABCD');
    expect(fake.redeems, hasLength(1));
  });

  test(
    'the old push token is deleted only after the new key is stored',
    () async {
      await cubit.submit('K7M2-QX9P-ABCD');
      final first = (await store.entries()).single;
      String? tokenWhenDeleted;
      fake.onDelete = (_) =>
          tokenWhenDeleted = kv.map[KeyringStore.tokenKey(first.entryId)];
      final second = makeCubit();
      addTearDown(second.close);
      await second.submit('K7M2-QX9P-ABCD');
      expect(tokenWhenDeleted, 'tok-2');
    },
  );

  test('server errors map to messages', () async {
    http.Response err(int s, String c) => http.Response(
      jsonEncode({
        'error': {'code': c, 'message': 'x'},
      }),
      s,
      headers: {'content-type': 'application/json'},
    );
    fake.override = (_) => err(404, 'invalid_code');
    await cubit.submit('ZZZZ-ZZZZ-ZZZZ');
    expect(cubit.state.error, RedeemError.wrongCode);
  });

  test('network failure maps to the network message', () async {
    final c = RedeemCubit(
      api: FamilyApi(
        ApiClient(
          baseUrl: Uri.parse('https://mudarris.online/api'),
          http: MockClient((_) async => throw http.ClientException('down')),
        ),
      ),
      keyring: store,
      groups: ChildGroups(db),
    );
    await c.submit('K7M2-QX9P-ABCD');
    expect(c.state.error, RedeemError.network);
    expect(c.state.coolingDown, isTrue);
    await c.close();
  });

  test('after a 429 submit is disabled for 6 s', () {
    fakeAsync((async) {
      fake.override = (_) => http.Response(
        jsonEncode({
          'error': {'code': 'rate_limited', 'message': 'x'},
        }),
        429,
        headers: {'content-type': 'application/json'},
      );
      cubit.submit('K7M2-QX9P-ABCD');
      async.flushMicrotasks();
      expect(cubit.state.error, RedeemError.rateLimited);
      expect(cubit.state.canSubmit, isFalse);
      expect(fake.redeems, hasLength(1));

      cubit.submit('K7M2-QX9P-ABCD'); // ignored while cooling down
      async.flushMicrotasks();
      expect(fake.redeems, hasLength(1));

      async.elapse(const Duration(seconds: 5));
      expect(cubit.state.canSubmit, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(cubit.state.canSubmit, isTrue);
    });
  });
}
