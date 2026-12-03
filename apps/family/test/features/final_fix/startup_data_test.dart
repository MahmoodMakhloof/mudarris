import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/startup.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/etag_cache.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/data/local_reset.dart';
import 'package:mudarris_family/data/push_unregister_queue.dart';
import 'package:mudarris_family/features/code_entry/redeem_cubit.dart';
import 'package:mudarris_family/features/lan_exam/lan_credentials_store.dart';

import '../../support/ffi_db_opener.dart';

class _Gate extends http.BaseClient {
  _Gate(this.inner);
  final http.Client inner;
  Completer<void>? lanGate;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/exam-lan/credentials')) {
      await lanGate?.future;
    }
    return inner.send(request);
  }
}

class _Lan extends LanCredentialsStore {
  _Lan(Database db, FamilyApi api, KeyringStore keyring, {this.fail = false})
    : super(db: db, api: api, keyring: keyring);
  final bool fail;
  final refreshed = <String>[];
  @override
  Future<void> refresh(String entryId) async {
    refreshed.add(entryId);
    if (fail) throw StateError('offline');
  }
}

void main() {
  group('A-I4: startup recovery', () {
    Widget gate({
      required Future<void> Function() init,
      required Future<void> Function() reset,
      Widget Function()? app,
    }) => StartupGate(
      init: init,
      resetLocalData: reset,
      app:
          app ??
          () => const Directionality(
            textDirection: TextDirection.rtl,
            child: Text('APP-READY'),
          ),
    );

    testWidgets('a failing initializer shows the recovery screen, no crash', (
      t,
    ) async {
      await t.pumpWidget(
        gate(
          init: () async => throw const CorruptKeyException('db_key_family'),
          reset: () async {},
        ),
      );
      await t.pump();
      await t.pump();
      expect(find.text(rescanCodesNotice), findsOneWidget);
      expect(find.text('APP-READY'), findsNothing);
      expect(find.byKey(const Key('startup-reset')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('reset is confirmed, wipes local data, starts again once', (
      t,
    ) async {
      var inits = 0;
      var resets = 0;
      await t.pumpWidget(
        gate(
          init: () async {
            inits++;
            if (resets == 0) throw StateError('db is v9, app expects v1');
          },
          reset: () async => resets++,
        ),
      );
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const Key('startup-reset')));
      await t.pump();
      await t.pump();
      // A confirmation first: nothing is wiped by one tap.
      expect(resets, 0);
      await t.tap(find.byKey(const Key('startup-reset-confirm')));
      await t.pump();
      await t.pump();
      await t.pump();
      expect(resets, 1);
      expect(inits, 2);
      expect(find.text('APP-READY'), findsOneWidget);
    });

    testWidgets('a failing reset stays on the recovery screen', (t) async {
      await t.pumpWidget(
        gate(
          init: () async => throw StateError('x'),
          reset: () async => throw StateError('keystore'),
        ),
      );
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const Key('startup-reset')));
      await t.pump();
      await t.tap(find.byKey(const Key('startup-reset-confirm')));
      await t.pump();
      await t.pump();
      await t.pump();
      expect(find.text(rescanCodesNotice), findsOneWidget);
      expect(find.byKey(const Key('startup-reset')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    test('the local reset deletes the db files and the db key, keeps the '
        'device id, and hands every key_* to the unregister queue', () async {
      final dir = await Directory.systemTemp.createTemp('family-reset');
      addTearDown(() => dir.delete(recursive: true));
      for (final s in ['', '-journal', '-wal', '-shm']) {
        File('${dir.path}/$familyDbFileName$s').writeAsStringSync('x');
      }
      final kv = FakeSecureKv()
        ..map.addAll({
          familyDbKeyName: 'AAAA',
          'key_a': 'tokA',
          'key_b': 'tokB',
          'lan_device_id': 'dev-1',
        });
      await resetFamilyLocalData(kv: kv, databasePath: dir.path);
      expect(dir.listSync(), isEmpty);
      expect(kv.map[familyDbKeyName], isNull);
      expect(kv.map.keys.where((k) => k.startsWith('key_')), isEmpty);
      expect(kv.map['unreg_a'], 'tokA');
      expect(kv.map['unreg_b'], 'tokB');
      expect(kv.map['lan_device_id'], 'dev-1');
    });
  });

  group('A-I6: push unregister retries, orphan keys', () {
    late Database db;
    late FakeSecureKv kv;
    late FakeFamilyApi fake;
    late FamilyApi api;
    late PushUnregisterQueue queue;
    late String token;

    setUp(() async {
      db = await FfiDbOpener().open();
      kv = FakeSecureKv();
      fake = FakeFamilyApi();
      api = FamilyApi(
        ApiClient(
          baseUrl: Uri.parse('https://mudarris.online/api'),
          http: fake.client,
        ),
      );
      queue = PushUnregisterQueue(kv: kv, api: api);
      final code = fake.issueCode(FamilyScope.parent);
      token = (await api.redeem(code)).deviceToken;
    });
    tearDown(() => db.close());

    int deletes() => fake.requests.where((r) => r.method == 'DELETE').length;

    test(
      'a failed unregister stays queued and is retried on the next open',
      () async {
        await queue.enqueue('e1', token);
        fake.force('/family/push-token', 503, times: 1);
        await queue.flush();
        expect(kv.map['unreg_e1'], token, reason: 'kept for the next open');
        await queue.flush();
        expect(kv.map.keys.where((k) => k.startsWith('unreg_')), isEmpty);
        expect(deletes(), 2);
      },
    );

    test('a 401 ends the retries (the token is dead already)', () async {
      await queue.enqueue('e1', token);
      fake.revokeDevice(token);
      await queue.flush();
      expect(kv.map.keys.where((k) => k.startsWith('unreg_')), isEmpty);
      expect(deletes(), 1);
    });

    test('a network failure is kept too', () async {
      final q = PushUnregisterQueue(
        kv: kv,
        api: FamilyApi(
          ApiClient(
            baseUrl: Uri.parse('https://mudarris.online/api'),
            http: _Down(),
          ),
        ),
      );
      await q.enqueue('e1', token);
      await q.flush();
      expect(kv.map['unreg_e1'], token);
    });

    test('removeKey queues the unregister before it sends it', () async {
      final keyring = KeyringStore(db, kv);
      final code = fake.issueCode(FamilyScope.parent, tenantId: 'tZ');
      final entry = await keyring.add(await api.redeem(code), code);
      await ChildGroups(db).assign(entry);
      final reads = FamilyReadRepository(
        api: api,
        keyring: keyring,
        cache: EtagCache(db),
        unregister: queue,
      );
      fake.force('/family/push-token', 503);
      await reads.removeKey(entry.entryId);
      await pumpEventQueue();
      expect(await keyring.byId(entry.entryId), isNull);
      expect(kv.map.keys.where((k) => k.startsWith('key_')), isEmpty);
      expect(
        kv.map['unreg_${entry.entryId}'],
        isNotNull,
        reason: 'the failed DELETE is retried on the next open',
      );
      fake.clearForce();
      await queue.flush();
      expect(kv.map.keys.where((k) => k.startsWith('unreg_')), isEmpty);
    });

    test('removeKey queues nothing when the local drop fails', () async {
      final keyring = KeyringStore(db, kv);
      final code = fake.issueCode(FamilyScope.parent, tenantId: 'tZ');
      final entry = await keyring.add(await api.redeem(code), code);
      await ChildGroups(db).assign(entry);
      final reads = FamilyReadRepository(
        api: api,
        keyring: keyring,
        cache: EtagCache(db),
        unregister: queue,
      );
      kv.deleteErrorOnce = StateError('keystore down');
      await expectLater(reads.removeKey(entry.entryId), throwsStateError);
      await pumpEventQueue();
      expect(await keyring.byId(entry.entryId), isNotNull);
      expect(kv.map.keys.where((k) => k.startsWith('unreg_')), isEmpty);
      await queue.flush();
      expect(deletes(), 0, reason: 'a live key is never unregistered');
    });

    test('orphaned key_* secrets move to the queue (DB recovery)', () async {
      kv.map.addAll({
        familyDbKeyName: 'AAAA',
        'key_a': 'tokA',
        'key_b': 'tokB',
        'lan_device_id': 'dev-1',
      });
      await queue.adoptOrphans();
      expect(kv.map.keys.where((k) => k.startsWith('key_')), isEmpty);
      expect(kv.map['unreg_a'], 'tokA');
      expect(kv.map['unreg_b'], 'tokB');
      expect(kv.map[familyDbKeyName], 'AAAA');
      expect(kv.map['lan_device_id'], 'dev-1');
    });
  });

  group('A-I5: LAN credentials after redeem, and a late refresh', () {
    late Database db;
    late FakeSecureKv kv;
    late FakeFamilyApi fake;
    late FamilyApi api;
    late KeyringStore keyring;
    late _Gate gate;

    setUp(() async {
      db = await FfiDbOpener().open();
      kv = FakeSecureKv();
      fake = FakeFamilyApi();
      gate = _Gate(fake.client);
      api = FamilyApi(
        ApiClient(
          baseUrl: Uri.parse('https://mudarris.online/api'),
          http: gate,
        ),
      );
      keyring = KeyringStore(db, kv);
    });
    tearDown(() => db.close());

    test('a successful redeem fetches credentials, unawaited', () async {
      final lan = _Lan(db, api, keyring);
      final code = fake.issueCode(FamilyScope.student);
      final cubit = RedeemCubit(
        api: api,
        keyring: keyring,
        groups: ChildGroups(db),
        lan: lan,
      );
      addTearDown(cubit.close);
      await cubit.submit(code);
      await pumpEventQueue();
      expect(cubit.state.status, RedeemStatus.success);
      final entry = (await keyring.entries()).single;
      expect(lan.refreshed, [entry.entryId]);
    });

    test('a failing credentials fetch never fails the redeem', () async {
      final lan = _Lan(db, api, keyring, fail: true);
      final code = fake.issueCode(FamilyScope.student);
      final cubit = RedeemCubit(
        api: api,
        keyring: keyring,
        groups: ChildGroups(db),
        lan: lan,
      );
      addTearDown(cubit.close);
      await cubit.submit(code);
      await pumpEventQueue();
      expect(cubit.state.status, RedeemStatus.success);
      expect(lan.refreshed, hasLength(1));
    });

    test(
      'a refresh that finishes after its key was removed inserts nothing',
      () async {
        final store = LanCredentialsStore(db: db, api: api, keyring: keyring);
        final code = fake.issueCode(FamilyScope.student);
        final entry = await keyring.add(await api.redeem(code), code);
        gate.lanGate = Completer<void>();
        final pending = store.refresh(entry.entryId);
        await pumpEventQueue();
        await keyring.remove(entry.entryId);
        gate.lanGate!.complete();
        await pending;
        expect(await db.query('lan_credentials'), isEmpty);
      },
    );

    test('while the key exists the refresh still saves', () async {
      final store = LanCredentialsStore(db: db, api: api, keyring: keyring);
      final code = fake.issueCode(FamilyScope.student);
      final entry = await keyring.add(await api.redeem(code), code);
      await store.refresh(entry.entryId);
      expect(await db.query('lan_credentials'), hasLength(1));
    });
  });
}

class _Down extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw const SocketException('down');
}
