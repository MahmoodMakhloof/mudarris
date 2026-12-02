import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/app/di.dart';
import 'package:mudarris_teacher/app/sync_host.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:mudarris_teacher/data/sync/sync_coordinator.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../data/sync/harness.dart';
import '../support/fake_auth_cubit.dart';
import '../support/fake_sync.dart';
import '../support/ffi_db_opener.dart';

Future<void> settle([int ms = 40]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// A session over scripted flush/pull, recording what the coordinator did.
class ScriptedSession {
  ScriptedSession(this.db, {this.flushResult}) {
    coordinator = SyncCoordinator(
      flush: () async {
        flushes++;
        return flushResult?.call() ?? SendReport();
      },
      pull: () async {
        pulls++;
        return PullReport();
      },
      resetAndPull: () async => PullReport(),
      cursor: () async => 0,
      pollInterval: const Duration(minutes: 5),
    );
  }

  final Database db;
  final SendReport Function()? flushResult;
  late final SyncCoordinator coordinator;
  int flushes = 0;
  int pulls = 0;
}

void main() {
  late Database dbA;
  late Database dbB;

  setUp(() async {
    sqfliteFfiInit();
    dbA = await FfiDbOpener().open('a');
    dbB = await FfiDbOpener().open('b');
  });
  tearDown(() async {
    if (dbA.isOpen) await dbA.close();
    if (dbB.isOpen) await dbB.close();
  });

  SyncSession mk(ScriptedSession s) => SyncSession(
    db: s.db,
    coordinator: s.coordinator,
    controls: FakeSyncControls(SyncSnapshot(status: status())),
  );

  test('sync starts on AuthReady, stops when locked, restarts on the next ready',
      () async {
    final auth = FakeAuthCubit(const AuthSignedOut())..db = dbA;
    final s = ScriptedSession(dbA);
    var builds = 0;
    final host = SyncHost(
      auth: auth,
      build: (db) {
        builds++;
        return mk(s);
      },
    );
    await settle();
    expect(builds, 0, reason: 'nothing before ready');
    expect(host.controls, isNull);

    auth.set(readyAs('owner'));
    await settle();
    expect(builds, 1);
    expect(s.flushes, 1, reason: 'start() flushes once');
    expect(host.controls, isNotNull);

    auth.set(lockedAs('owner'));
    await settle();
    await s.coordinator.syncNow();
    expect(s.flushes, 1, reason: 'a locked app does not sync');

    auth.set(readyAs('owner'));
    await settle();
    expect(builds, 1, reason: 'same database: same session');
    expect(s.flushes, 2, reason: 'every new AuthReady restarts the sync');
    await host.dispose();
  });

  test('sign-out, expiry and must-change-password drop the session', () async {
    for (final gone in <AuthState>[
      const AuthSignedOut(),
      const AuthExpired('token_reused'),
      const AuthMustChangePassword(fakeUser, fakeTenant),
    ]) {
      final auth = FakeAuthCubit(const AuthSignedOut())..db = dbA;
      final s = ScriptedSession(dbA);
      final host = SyncHost(auth: auth, build: (_) => mk(s));
      auth.set(readyAs('owner'));
      await settle();
      expect(host.controls, isNotNull);
      expect(s.flushes, 1);

      auth.set(gone);
      await settle();
      expect(host.controls, isNull, reason: '$gone');
      await s.coordinator.syncNow();
      expect(s.flushes, 1, reason: 'coordinator disposed');
      await host.dispose();
    }
  });

  test('lock then unlock keeps the same session', () async {
    final auth = FakeAuthCubit(const AuthSignedOut())..db = dbA;
    final s = ScriptedSession(dbA);
    var builds = 0;
    final host = SyncHost(
      auth: auth,
      build: (_) {
        builds++;
        return mk(s);
      },
    );
    auth.set(readyAs('owner'));
    await settle();
    auth.set(lockedAs('owner'));
    await settle();
    expect(host.controls, isNotNull);
    auth.set(readyAs('owner'));
    await settle();
    expect(builds, 1);
    await host.dispose();
  });

  test('a closed database drops the session instead of keeping it', () async {
    final auth = FakeAuthCubit(const AuthSignedOut())..db = dbA;
    final s = ScriptedSession(dbA);
    final host = SyncHost(auth: auth, build: (_) => mk(s));
    auth.set(readyAs('owner'));
    await settle();
    await dbA.close();
    auth.set(readyAs('owner'));
    await settle();
    expect(host.controls, isNull);
    await host.dispose();
  });

  test('a different tenant database gets a new session; the old one is disposed',
      () async {
    final auth = FakeAuthCubit(const AuthSignedOut())..db = dbA;
    final sessions = <ScriptedSession>[];
    final host = SyncHost(
      auth: auth,
      build: (db) {
        final s = ScriptedSession(db);
        sessions.add(s);
        return mk(s);
      },
    );
    auth.set(readyAs('owner'));
    await settle();
    auth.set(const AuthSignedOut());
    auth.db = dbB;
    auth.set(readyAs('owner'));
    await settle();
    expect(sessions.map((s) => s.db), [dbA, dbB]);
    expect(sessions[0].flushes, 1);
    expect(sessions[1].flushes, 1);
    // The first coordinator is gone: a sync request does nothing.
    await sessions[0].coordinator.syncNow();
    expect(sessions[0].flushes, 1);
    await host.dispose();
  });

  test('paused and resumed reach the current coordinator', () async {
    final auth = FakeAuthCubit(const AuthSignedOut())..db = dbA;
    final s = ScriptedSession(dbA);
    final host = SyncHost(auth: auth, build: (_) => mk(s));
    auth.set(readyAs('owner'));
    await settle();
    final before = s.pulls;
    host.onPaused();
    host.onResumed();
    await settle();
    expect(s.pulls, greaterThan(before), reason: 'resume pulls');
    await host.dispose();
  });

  test(
    'a sync requested while backed off is re-requested by the retry timer',
    () async {
      final auth = FakeAuthCubit(const AuthSignedOut())..db = dbA;
      final s = ScriptedSession(
        dbA,
        flushResult: () => SendReport()
          ..error = 'timeout'
          ..retryAfter = const Duration(milliseconds: 150),
      );
      final host = SyncHost(auth: auth, build: (_) => mk(s));
      auth.set(readyAs('owner'));
      await settle();
      expect(s.flushes, 1);
      await host.controls!.syncNow();
      expect(s.flushes, 1, reason: 'still inside retryAfter');
      await settle(220);
      expect(s.flushes, greaterThanOrEqualTo(2));
      await host.dispose();
    },
  );

  group('buildSyncSession (production wiring)', () {
    late Harness h;
    setUp(() async => h = await Harness.create());
    tearDown(() => h.db.close());

    test(
      'builds Outbox/engine/applier/coordinator over the db; start() flushes the outbox',
      () async {
        final session = buildSyncSession(
          h.db,
          api: h.api,
          specs: testSpecs(),
        );
        final id = await session.outbox!.enqueue(
          'student.create',
          studentPayload(1),
        );
        await session.coordinator.start();
        await settle(100);
        expect(h.fake.sync.recorded.map((c) => c.commandId), [id]);
        expect(await session.outbox!.count(), 0);
        final snap = await session.controls.snapshot();
        expect(snap.status.pending, 0);
        await session.dispose();
      },
    );

    test(
      'the session profile sees feed pulls through the coordinator (changes '
      'stream is wired)',
      () async {
        final session = buildSyncSession(
          h.db,
          api: h.api,
          specs: testSpecs(),
        );
        final profile = session.profile!;
        final seen = <String?>[];
        final sub = profile.watch().listen((p) => seen.add(p?.displayName));
        await settle(50);
        expect(seen, [null], reason: 'nothing pulled yet');
        await session.coordinator.start();
        await settle(300);
        expect(seen.last, isNotNull, reason: 'the pulled profile row arrived');
        await sub.cancel();
        await session.dispose();
      },
    );
  });
}
