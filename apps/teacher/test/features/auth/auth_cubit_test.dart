import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/db_opener.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/session/pin_lock.dart';
import 'package:mudarris_teacher/data/session/session_outbox.dart';
import 'package:mudarris_teacher/data/session/session_store.dart';
import 'package:mudarris_teacher/data/session/token_manager.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/ffi_db_opener.dart';
import '../../support/memory_kv.dart';

/// Forwards to the fake and keeps every request body.
class _Recording extends http.BaseClient {
  _Recording(this.inner);
  final http.Client inner;
  final List<(String, Object?)> bodies = [];

  /// The fake does not model `POST /auth/signup`; when set, a signup is answered
  /// with this staff user's login (201), which is the signup answer's shape.
  (String, String)? signupAs;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is http.Request && request.body.isNotEmpty) {
      bodies.add((request.url.path, jsonDecode(request.body)));
    }
    final as = signupAs;
    if (as != null && request.url.path.endsWith('/auth/signup')) {
      final login = http.Request(
        'POST',
        request.url.replace(
          pathSegments: [
            ...request.url.pathSegments.take(
              request.url.pathSegments.length - 1,
            ),
            'login',
          ],
        ),
      )..body = jsonEncode({'email': as.$1, 'password': as.$2});
      final r = await inner.send(login);
      return http.StreamedResponse(r.stream, 201, headers: r.headers);
    }
    return inner.send(request);
  }
}

class _Harness {
  _Harness._(this.fake, this.http, this.kv, this.dir, this.clockBox);

  final FakeApi fake;
  final _Recording http;
  final MemoryKv kv;
  final Directory dir;
  final List<DateTime> clockBox;

  static Future<_Harness> create() async {
    final fake = FakeApi();
    final dir = await Directory.systemTemp.createTemp('auth_cubit_test');
    return _Harness._(fake, _Recording(fake.client), MemoryKv(), dir, [
      DateTime.utc(2026, 12, 1, 10),
    ]);
  }

  late final opener = FfiDbOpener(directory: dir.path);
  late final store = SessionStore(kv);
  // Low PBKDF2 cost for speed (production stays at 210000).
  late final pin = PinLock(kv, iterations: 1000);

  StaffClients clients() =>
      StaffClients.build(baseUrl: fake.baseUrl, http: http, store: store);

  AuthCubit cubit({
    StaffClients? c,
    SessionOutbox Function(Database db)? outboxFor,
    Future<void> Function(String tenantId)? clearLanSecret,
  }) => AuthCubit(
    clients: c ?? clients(),
    session: store,
    pin: pin,
    openDb: (t) => openTenantDb(opener, t),
    deviceName: () async => 'samsung SM-A515F',
    outboxFor: outboxFor,
    clearLanSecret: clearLanSecret,
    clock: () => clockBox.last,
    // Monotonic time follows the test clock's advance.
    monotonic: () => clockBox.last.difference(clockBox.first),
  );

  Future<void> dispose() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

Future<void> _queue(Database db, int n) async {
  for (var i = 0; i < n; i++) {
    await db.insert(LocalTables.outbox, {
      'command_id': 'cmd-$i',
      'type': 'payment.record',
      'payload': '{"amount":"100.00"}',
      'client_ts': '2026-12-01T12:00:00+02:00',
      'created_at': 0,
    });
  }
}

Future<int> _outboxCount(Database db) async =>
    (await db.rawQuery('SELECT count(*) AS n FROM outbox')).first['n']! as int;

/// Makes the stored refresh token stale (as if another device used it) and expires
/// the access token: the next staff call ends in `token_reused`.
Future<void> _staleSession(_Harness h) async {
  final stale = (await h.store.read())!;
  await StaffAuthApi(
    ApiClient(baseUrl: h.fake.baseUrl, http: h.fake.client),
  ).refresh(stale);
  h.fake.expireAccess();
}

void main() {
  late _Harness h;

  setUp(() async => h = await _Harness.create());
  tearDown(() async => h.dispose());

  test('login lands in ready with claims and sends the device name', () async {
    final c = h.cubit();
    expect(await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword), isNull);
    final s = c.state as AuthReady;
    expect(s.claims.role, 'owner');
    expect(s.user.id, FakeApi.ownerId);
    expect(s.tenant.id, FakeApi.tenantId);
    final login = h.http.bodies.firstWhere((b) => b.$1.endsWith('/auth/login'));
    expect((login.$2 as Map)['deviceName'], 'samsung SM-A515F');
    // The tenant DB records whose session it holds.
    final row = await c.database!.query(
      LocalTables.syncState,
      where: 'key = ?',
      whereArgs: [SyncStateKeys.userId],
    );
    expect(row.single['value'], FakeApi.ownerId);
    await c.close();
  });

  test('a wrong password is an api failure with its code', () async {
    final c = h.cubit();
    await c.start();
    final f = await c.login(FakeApi.ownerEmail, 'nope-nope');
    expect(f, const AuthFailure.api('invalid_credentials'));
    expect(c.state, isA<AuthSignedOut>());
    expect(await h.store.read(), isNull);
    await c.close();
  });

  test('offline login is a network failure', () async {
    final c = h.cubit();
    h.fake.setOffline(true);
    final f = await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    expect(f, const AuthFailure.network());
    await c.close();
  });

  test('logout with 2 queued commands throws OutboxNotEmpty(2); force drops '
      'them, logs them as dropped and sends the push token', () async {
    await h.store.setPushToken('fcm-1');
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    expect(h.fake.pushTokensOf(FakeApi.ownerId), {'fcm-1'});
    final db = c.database!;
    await _queue(db, 2);

    await expectLater(
      c.logout(),
      throwsA(
        isA<OutboxNotEmpty>()
            .having((e) => e.count, 'count', 2)
            .having((e) => e.entries.length, 'entries', 2),
      ),
    );
    expect(c.state, isA<AuthReady>());
    expect(await h.store.read(), isNotNull);

    await c.logout(force: true);
    expect(c.state, isA<AuthSignedOut>());
    final logout = h.http.bodies.firstWhere(
      (b) => b.$1.endsWith('/auth/logout'),
    );
    expect((logout.$2 as Map)['pushToken'], 'fcm-1');
    expect(h.fake.pushTokensOf(FakeApi.ownerId), isEmpty);
    expect(await h.store.read(), isNull);
    expect(await h.store.pushToken(), 'fcm-1');

    final reopened = (await openTenantDb(h.opener, FakeApi.tenantId)).db;
    expect(await _outboxCount(reopened), 0);
    final log = await reopened.query(LocalTables.commandLog);
    expect(log.map((r) => r['status']), ['dropped', 'dropped']);
    await c.close();
  });

  group('B-I2: the LAN secret is cleared', () {
    late List<String> cleared;
    setUp(() => cleared = []);
    Future<void> clear(String t) async => cleared.add(t);

    test('on logout', () async {
      final c = h.cubit(clearLanSecret: clear);
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await c.logout();
      expect(cleared, [FakeApi.tenantId]);
      await c.close();
    });

    test('on a forced logout', () async {
      final c = h.cubit(clearLanSecret: clear);
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await _queue(c.database!, 1);
      await c.logout(force: true);
      expect(cleared, [FakeApi.tenantId]);
      await c.close();
    });

    test('on PIN lockout (use password)', () async {
      final c = h.cubit(clearLanSecret: clear);
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await h.pin.set('1234');
      c.appPaused();
      h.clockBox.add(h.clockBox.last.add(const Duration(minutes: 6)));
      await c.appResumed();
      await c.usePassword();
      expect(cleared, [FakeApi.tenantId]);
      await c.close();
    });

    test('on session expiry', () async {
      final clients = h.clients();
      final c = h.cubit(c: clients, clearLanSecret: clear);
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await _staleSession(h);
      await expectLater(clients.auth.me(), throwsA(isA<ApiException>()));
      await pumpEventQueue();
      expect(c.state, isA<AuthExpired>());
      expect(cleared, [FakeApi.tenantId]);
      await c.close();
    });

    test('a failing clear never blocks the logout', () async {
      final c = h.cubit(clearLanSecret: (_) async => throw StateError('kv'));
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await c.logout();
      expect(c.state, isA<AuthSignedOut>());
      await c.close();
    });
  });

  test('an empty outbox logs out without force', () async {
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    await c.logout();
    expect(c.state, isA<AuthSignedOut>());
    await c.close();
  });

  test(
    'token_reused expires the session and keeps the outbox; a different '
    'user is refused before any token is stored; the same user gets back in',
    () async {
      h.fake.addStaff(
        email: 'cashier@mudarris.test',
        password: 'cashier-pass-1',
        displayName: 'كاشير',
        role: 'cashier',
      );
      final clients = h.clients();
      final c = h.cubit(c: clients);
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      final db = c.database!;
      await _queue(db, 2);

      await _staleSession(h);
      await expectLater(clients.auth.me(), throwsA(isA<ApiException>()));
      await pumpEventQueue();
      expect(c.state, const AuthExpired('token_reused'));
      expect(await _outboxCount(db), 2);

      h.kv.log.clear();
      final f = await c.login('cashier@mudarris.test', 'cashier-pass-1');
      expect(f, const AuthFailure.otherUserPending('المالك'));
      expect(h.kv.log, isEmpty, reason: 'no token or identity was stored');
      expect(c.state, const AuthExpired('token_reused'));
      expect(await _outboxCount(db), 2);

      expect(await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword), isNull);
      expect(c.state, isA<AuthReady>());
      expect(await _outboxCount(c.database!), 2);
      await c.close();
    },
  );

  test(
    'a different user with an empty outbox may log in; the PIN is cleared',
    () async {
      h.fake.addStaff(email: 'x@mudarris.test', password: 'x-pass-123');
      final c = h.cubit();
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await h.pin.set('1234');
      await c.logout();
      expect(await c.login('x@mudarris.test', 'x-pass-123'), isNull);
      expect(c.state, isA<AuthReady>());
      expect(await h.pin.isSet(), isFalse);
      await c.close();
    },
  );

  test('mustChangePassword routes to change-password; afterwards the push '
      'token is re-registered and the session is ready', () async {
    final id = h.fake.addStaff(
      email: 'new@mudarris.test',
      password: 'temp-pass-1',
      mustChangePassword: true,
    );
    await h.store.setPushToken('fcm-2');
    final c = h.cubit();
    await c.login('new@mudarris.test', 'temp-pass-1');
    expect(c.state, isA<AuthMustChangePassword>());
    expect(await h.store.mustChangePassword(), isTrue);

    expect(
      await c.changePassword(current: 'temp-pass-1', next: 'final-pass-1'),
      isNull,
    );
    expect(c.state, isA<AuthReady>());
    expect(h.fake.pushTokensOf(id), {'fcm-2'});
    expect(await h.store.mustChangePassword(), isFalse);
    await c.close();
  });

  test('wrong current password is a failure and keeps the state', () async {
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    final f = await c.changePassword(
      current: 'bad-pass-1',
      next: 'next-pass-1',
    );
    expect(f, const AuthFailure.api('wrong_password'));
    expect(c.state, isA<AuthReady>());
    await c.close();
  });

  test('a 401 from change-password itself is not a session expiry', () async {
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    h.fake.failNext(route: 'POST /auth/change-password', times: 2, status: 401);
    final f = await c.changePassword(
      current: FakeApi.ownerPassword,
      next: 'next-pass-1',
    );
    expect(f, const AuthFailure.api('unauthorized'));
    expect(c.state, isA<AuthReady>());
    expect(await h.store.read(), isNotNull);
    await c.close();
  });

  test('change-password works after the access token expired', () async {
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    h.fake.expireAccess();
    expect(
      await c.changePassword(
        current: FakeApi.ownerPassword,
        next: 'next-pass-1',
      ),
      isNull,
    );
    expect(c.state, isA<AuthReady>());
    await c.close();
  });

  test('startup refreshes before the first staff call', () async {
    final first = h.cubit();
    await first.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    await first.close();
    h.fake.requests.clear();

    final c = h.cubit();
    await c.start();
    expect(c.state, isA<AuthReady>());
    expect(h.fake.requests.first, 'POST /auth/refresh');
    expect(h.fake.requests, contains('GET /auth/me'));
    expect(h.fake.refreshCount, 1);
    await c.close();
  });

  test('startup offline uses the cached claims', () async {
    final first = h.cubit();
    await first.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    await first.close();
    h.fake.setOffline(true);
    final c = h.cubit();
    await c.start();
    expect((c.state as AuthReady).claims.role, 'owner');
    await c.close();
  });

  test(
    'startup with a dead refresh token expires and keeps identity',
    () async {
      final first = h.cubit();
      await first.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await first.close();
      await _staleSession(h);
      final c = h.cubit();
      await c.start();
      expect(c.state, const AuthExpired('token_reused'));
      expect((await h.store.user())!.id, FakeApi.ownerId);
      await c.close();
    },
  );

  test('startup without a session is signed out', () async {
    final c = h.cubit();
    await c.start();
    expect(c.state, isA<AuthSignedOut>());
    await c.close();
  });

  test('a cold start with a PIN is locked; the right PIN unlocks', () async {
    final first = h.cubit();
    await first.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    await h.pin.set('1234');
    await first.close();
    final c = h.cubit();
    await c.start();
    expect(c.state, isA<AuthLocked>());
    expect(await c.unlock('1234'), const PinResult.ok());
    expect(c.state, isA<AuthReady>());
    await c.close();
  });

  test('5 wrong PINs lock out and require a password login', () async {
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    await h.pin.set('1234');
    c.appPaused();
    h.clockBox.add(h.clockBox.last.add(const Duration(minutes: 6)));
    await c.appResumed();
    expect(c.state, isA<AuthLocked>());
    for (var i = 4; i >= 1; i--) {
      expect(await c.unlock('0000'), PinResult.wrong(i));
    }
    expect(await c.unlock('0000'), const PinResult.lockedOut());
    expect(c.state, const AuthExpired(AuthExpired.pinLockedOut));
    expect(await h.store.read(), isNull);

    expect(await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword), isNull);
    expect(c.state, isA<AuthReady>());
    expect(await h.pin.verify('1234'), const PinResult.ok());
    await c.close();
  });

  test('resume before 5 minutes, or without a PIN, does not lock', () async {
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    c.appPaused();
    h.clockBox.add(h.clockBox.last.add(const Duration(minutes: 10)));
    await c.appResumed();
    expect(c.state, isA<AuthReady>(), reason: 'no PIN set');
    await h.pin.set('1234');
    c.appPaused();
    h.clockBox.add(h.clockBox.last.add(const Duration(minutes: 4)));
    await c.appResumed();
    expect(c.state, isA<AuthReady>());
    await c.close();
  });

  test('requestReset posts the email', () async {
    final c = h.cubit();
    expect(await c.requestReset('who@mudarris.test'), isNull);
    expect(h.fake.passwordResetRequests, ['who@mudarris.test']);
    h.fake.sendsMail = false;
    expect(
      await c.requestReset('who@mudarris.test'),
      const AuthFailure.mailOff(),
    );
    await c.close();
  });

  test('signup creates a session in ready', () async {
    h.fake.addStaff(
      email: 'teacher@mudarris.test',
      password: 'signup-pass-1',
      role: 'supervisor',
    );
    h.http.signupAs = ('teacher@mudarris.test', 'signup-pass-1');
    final c = h.cubit();
    final f = await c.signup(
      email: ' teacher@mudarris.test ',
      password: 'signup-pass-1',
      displayName: 'سارة',
      teacherName: 'أ. سارة',
      acceptTerms: true,
    );
    expect(f, isNull);
    expect(c.state, isA<AuthReady>());
    final body = h.http.bodies.firstWhere((b) => b.$1.endsWith('/auth/signup'));
    expect(body.$2, {
      'email': 'teacher@mudarris.test',
      'password': 'signup-pass-1',
      'displayName': 'سارة',
      'teacherName': 'أ. سارة',
      'acceptTerms': true,
    });
    await c.close();
  });

  test('signup with a short password fails before any request', () async {
    final c = h.cubit();
    final f = await c.signup(
      email: 'a@b.test',
      password: 'short',
      displayName: 'x',
      teacherName: 'y',
      acceptTerms: true,
    );
    expect(f, const AuthFailure.api('validation_failed'));
    expect(h.fake.requests, isEmpty);
    await c.close();
  });

  test('a recovered (unreadable) DB leaves the one-time notice flag', () async {
    final c = h.cubit();
    await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    await c.close();
    // Corrupt the file so the next open must recover.
    final f = File(tenantDbPath(h.dir.path, FakeApi.tenantId));
    await f.writeAsString('not a database at all, just text' * 64);
    final c2 = h.cubit();
    await c2.start();
    final rows = await c2.database!.query(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: [SessionPrefKeys.dbRecoveryNotice],
    );
    expect(rows, hasLength(1));
    await c2.close();
  });

  group('fix round 1', () {
    test(
      'I2: a new user never inherits the previous user\'s cached claims',
      () async {
        h.fake.addStaff(
          email: 'cashier@mudarris.test',
          password: 'cashier-pass-1',
          displayName: 'كاشير',
          role: 'cashier',
        );
        final clients = h.clients();
        final c = h.cubit(c: clients);
        await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
        expect((await h.store.claims())!.role, 'owner');
        await _staleSession(h);
        await expectLater(clients.auth.me(), throwsA(isA<ApiException>()));
        await pumpEventQueue();
        expect(c.state, isA<AuthExpired>());

        h.fake.failNext(route: 'GET /auth/me', status: 500);
        expect(
          await c.login('cashier@mudarris.test', 'cashier-pass-1'),
          isNull,
        );
        final s = c.state as AuthReady;
        expect(s.user.email, 'cashier@mudarris.test');
        expect(s.claims.role, isNot('owner'));
        expect(s.claims.perms, isEmpty);
        expect(s.claims.userId, s.user.id);
        final stored = await h.store.claims();
        expect(stored?.userId, isNot(FakeApi.ownerId));
        await c.close();
      },
    );

    test('I3: a different user (empty outbox) wipes the previous user\'s '
        'synced view', () async {
      final bId = h.fake.addStaff(
        email: 'b@mudarris.test',
        password: 'b-pass-1234',
      );
      final c = h.cubit();
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      final db = c.database!;
      for (final spec in kFeedTables) {
        await db.insert(spec.table, spec.toRow('row-1', {'id': 'row-1'}));
      }
      await db.insert(LocalTables.commandLog, {
        'command_id': 'old-1',
        'type': 'student.patch',
        'status': 'rejected',
      });
      await db.insert(LocalTables.ackedCommands, {
        'command_id': 'old-2',
        'type': 'student.patch',
        'ack_seq': 7,
        'acked_at': 1,
      });
      for (final k in [
        SyncStateKeys.cursor,
        SyncStateKeys.permsKey,
        SyncStateKeys.lastPullAt,
      ]) {
        await db.insert(LocalTables.syncState, {'key': k, 'value': '42'});
      }
      await c.logout();

      h.fake.failNext(route: 'GET /auth/me', status: 500);
      expect(await c.login('b@mudarris.test', 'b-pass-1234'), isNull);
      final db2 = c.database!;
      for (final spec in kFeedTables) {
        expect(await db2.query(spec.table), isEmpty, reason: spec.table);
      }
      expect(await db2.query(LocalTables.commandLog), isEmpty);
      expect(await db2.query(LocalTables.ackedCommands), isEmpty);
      final state = {
        for (final r in await db2.query(LocalTables.syncState))
          r['key']: r['value'],
      };
      expect(state.containsKey(SyncStateKeys.cursor), isFalse);
      expect(state.containsKey(SyncStateKeys.permsKey), isFalse);
      expect(state.containsKey(SyncStateKeys.lastPullAt), isFalse);
      expect(state[SyncStateKeys.userId], bId);
      expect((await h.store.claims())?.userId, isNot(FakeApi.ownerId));
      await c.close();
    });

    test('M2: the PIN lockout revoke sends the push token', () async {
      await h.store.setPushToken('fcm-9');
      final c = h.cubit();
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      expect(h.fake.pushTokensOf(FakeApi.ownerId), {'fcm-9'});
      await h.pin.set('1234');
      c.appPaused();
      h.clockBox.add(h.clockBox.last.add(const Duration(minutes: 6)));
      await c.appResumed();
      await c.usePassword();
      final logout = h.http.bodies.lastWhere(
        (b) => b.$1.endsWith('/auth/logout'),
      );
      expect((logout.$2 as Map)['pushToken'], 'fcm-9');
      expect(h.fake.pushTokensOf(FakeApi.ownerId), isEmpty);
      await c.close();
    });

    // Background lock: locks when EITHER clock says >= 5 min (fail closed).
    Future<AuthCubit> bgCubit(_Harness h, List<Duration> watch) async {
      final c = AuthCubit(
        clients: h.clients(),
        session: h.store,
        pin: h.pin,
        openDb: (t) => openTenantDb(h.opener, t),
        deviceName: () async => null,
        clock: () => h.clockBox.last,
        monotonic: () => watch.last,
      );
      await c.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await h.pin.set('1234');
      return c;
    }

    test('M3: device sleep (monotonic +5 s, wall +1 h) locks', () async {
      final watch = <Duration>[Duration.zero];
      final c = await bgCubit(h, watch);
      c.appPaused();
      h.clockBox.add(h.clockBox.last.add(const Duration(hours: 1)));
      watch.add(const Duration(seconds: 5));
      await c.appResumed();
      expect(c.state, isA<AuthLocked>());
      await c.close();
    });

    test('M3: clock set back (wall -1 h, monotonic +6 min) locks', () async {
      final watch = <Duration>[Duration.zero];
      final c = await bgCubit(h, watch);
      c.appPaused();
      h.clockBox.add(h.clockBox.last.subtract(const Duration(hours: 1)));
      watch.add(const Duration(minutes: 6));
      await c.appResumed();
      expect(c.state, isA<AuthLocked>());
      await c.close();
    });

    test('M3: both clocks small (+1 min) does not lock', () async {
      final watch = <Duration>[Duration.zero];
      final c = await bgCubit(h, watch);
      c.appPaused();
      h.clockBox.add(h.clockBox.last.add(const Duration(minutes: 1)));
      watch.add(const Duration(minutes: 1));
      await c.appResumed();
      expect(c.state, isA<AuthReady>());
      await c.close();
    });

    test(
      'M4: a start-up read error is a retryable state, not a hang',
      () async {
        final first = h.cubit();
        await first.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
        await first.close();
        h.kv.failReads.add(SessionStore.refreshTokenKey);
        final c = h.cubit();
        await c.start();
        expect(c.state, isA<AuthStartFailed>());
        h.kv.failReads.clear();
        await c.start();
        expect(c.state, isA<AuthReady>());
        await c.close();
      },
    );

    test('M4: a failure after tokens were issued revokes and reports '
        'internal_error', () async {
      final c = h.cubit(outboxFor: (_) => _ThrowingOutbox());
      h.fake.addStaff(email: 'b@mudarris.test', password: 'b-pass-1234');
      // Make the DB belong to someone else so the outbox is consulted.
      final first = h.cubit();
      await first.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await first.close();
      final f = await c.login('b@mudarris.test', 'b-pass-1234');
      expect(f, const AuthFailure.api('internal_error'));
      expect(c.state, isNot(isA<AuthReady>()));
      expect(
        await h.store.read(),
        isNot(startsWith('ref-')),
        reason: 'B\'s token was never kept',
      );
      expect(
        h.http.bodies.where((b) => b.$1.endsWith('/auth/logout')),
        isNotEmpty,
        reason: 'the issued session is revoked',
      );
      await c.close();
    });
  });
}

class _ThrowingOutbox implements SessionOutbox {
  @override
  Future<int> count() => throw StateError('outbox unreadable');
  @override
  Future<List<PendingCommand>> pending() => throw StateError('x');
  @override
  Future<int> dropAllForLogout(DateTime at) => throw StateError('x');
}
