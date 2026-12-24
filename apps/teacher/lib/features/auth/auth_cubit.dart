import 'dart:async';
import 'dart:convert';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../data/db/db_opener.dart';
import '../../data/db/tables.dart';
import '../../data/session/pin_lock.dart';
import '../../data/session/session_outbox.dart';
import '../../data/session/session_store.dart';
import '../../data/session/token_manager.dart';
import '../../data/sync/outbox.dart';

// ------------------------------------------------------------------------ states

sealed class AuthState {
  const AuthState();
}

/// Before [AuthCubit.start] has read the stored session.
final class AuthStarting extends AuthState {
  const AuthStarting();
}

final class AuthSignedOut extends AuthState {
  const AuthSignedOut();
}

/// Logged in with a temporary password: every staff route but change-password
/// answers `403 must_change_password` until it is changed.
final class AuthMustChangePassword extends AuthState {
  const AuthMustChangePassword(this.user, this.tenant);

  final StaffUser user;
  final TenantRef tenant;
}

/// A session exists but the app-lock PIN must be entered first.
final class AuthLocked extends AuthState {
  const AuthLocked(this.claims, this.user, this.tenant);

  final Claims claims;
  final StaffUser user;
  final TenantRef tenant;
}

/// [AuthCubit.start] could not read the stored session (for example a transient
/// secure-storage error). Nothing was cleared; call [AuthCubit.start] again.
final class AuthStartFailed extends AuthState {
  const AuthStartFailed();
}

/// Signed in. Every transition into this state is a new instance (sync starts on
/// each one, Task 14).
final class AuthReady extends AuthState {
  const AuthReady(this.claims, this.user, this.tenant);

  final Claims claims;
  final StaffUser user;
  final TenantRef tenant;
}

/// The session ended without a logout: the refresh was refused (`token_reused` /
/// `invalid_token`) or the PIN was locked out. The outbox is kept; logging in again
/// as the same user resumes it.
final class AuthExpired extends AuthState {
  const AuthExpired(this.reason);

  static const pinLockedOut = 'pin_locked_out';

  final String reason;

  @override
  bool operator ==(Object other) =>
      other is AuthExpired && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;

  @override
  String toString() => 'AuthExpired($reason)';
}

// ------------------------------------------------------------------------ failures

/// Why a login, signup, change-password or reset request did not succeed. The UI
/// shows `errorMessageAr(code)` for [AuthApiFailure], never the server's message.
sealed class AuthFailure {
  const AuthFailure();

  const factory AuthFailure.api(String code) = AuthApiFailure;
  const factory AuthFailure.network() = AuthNetworkFailure;

  /// No link can be mailed: the server sends no mail to anybody yet.
  const factory AuthFailure.mailOff() = AuthMailOff;

  /// Another staff user of this tenant still has unsent commands on this phone.
  const factory AuthFailure.otherUserPending(String displayName) =
      AuthOtherUserPending;
}

final class AuthApiFailure extends AuthFailure {
  const AuthApiFailure(this.code);
  final String code;

  @override
  bool operator ==(Object other) =>
      other is AuthApiFailure && other.code == code;

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => 'AuthFailure.api($code)';
}

final class AuthNetworkFailure extends AuthFailure {
  const AuthNetworkFailure();

  @override
  bool operator ==(Object other) => other is AuthNetworkFailure;

  @override
  int get hashCode => 3;

  @override
  String toString() => 'AuthFailure.network';
}

final class AuthMailOff extends AuthFailure {
  const AuthMailOff();

  @override
  bool operator ==(Object other) => other is AuthMailOff;

  @override
  int get hashCode => 5;

  @override
  String toString() => 'AuthFailure.mailOff';
}

final class AuthOtherUserPending extends AuthFailure {
  const AuthOtherUserPending(this.displayName);
  final String displayName;

  @override
  bool operator ==(Object other) =>
      other is AuthOtherUserPending && other.displayName == displayName;

  @override
  int get hashCode => displayName.hashCode;

  @override
  String toString() => 'AuthFailure.otherUserPending($displayName)';
}

/// Thrown by [AuthCubit.logout] while commands are still queued. The settings page
/// (Task 17) lists [entries] and offers the typed `حذف` force logout.
class OutboxNotEmpty implements Exception {
  const OutboxNotEmpty(this.count, this.entries);

  final int count;
  final List<PendingCommand> entries;

  @override
  String toString() => 'OutboxNotEmpty($count)';
}

// ------------------------------------------------------------------------ cubit

typedef TenantDbOpen = Future<DbOpenResult> Function(String tenantId);

/// The staff session: login, signup, change-password, logout, password reset,
/// the PIN lock and session expiry.
///
/// Rules it keeps:
/// - Only a refused *refresh* (`SessionExpired` from [TokenManager]) expires the
///   session. A `401` from change-password itself is an ordinary failure.
/// - On startup the access token is refreshed before the first staff call.
/// - A different user of the same tenant is refused while the tenant DB holds
///   another user's unsent commands, before any token is stored.
/// - Logout is refused while commands are queued unless forced; logout sends the
///   device push token; after a password change the push token is re-registered.
class AuthCubit extends Cubit<AuthState> {
  AuthCubit({
    required StaffClients clients,
    required SessionStore session,
    required PinLock pin,
    required TenantDbOpen openDb,
    required Future<String?> Function() deviceName,
    SessionOutbox Function(Database db)? outboxFor,
    Future<void> Function(String tenantId)? clearLanSecret,
    DateTime Function()? clock,
    Duration Function()? monotonic,
  }) : _clients = clients,
       _session = session,
       _pin = pin,
       _openDb = openDb,
       _deviceName = deviceName,
       _outboxFor = outboxFor ?? ((db) => Outbox(db)),
       _clearLanSecret = clearLanSecret,
       _clock = clock ?? DateTime.now,
       _monotonic = monotonic ?? _defaultMonotonic,
       super(const AuthStarting()) {
    _events = clients.tokens.events.listen(_onAuthEvent);
  }

  final StaffClients _clients;
  final SessionStore _session;
  final PinLock _pin;
  final TenantDbOpen _openDb;
  final Future<String?> Function() _deviceName;
  final SessionOutbox Function(Database db) _outboxFor;

  /// Removes the tenant's LAN exam secret from secure storage (B-I2): called on
  /// logout, PIN lockout and session expiry, so a lost phone or a removed staff
  /// member does not keep the means to forge exam tickets.
  final Future<void> Function(String tenantId)? _clearLanSecret;
  final DateTime Function() _clock;

  /// Monotonic time for the background lock; combined with the wall clock
  /// because monotonic time stops while the device sleeps.
  final Duration Function() _monotonic;
  static final Stopwatch _stopwatch = Stopwatch()..start();
  static Duration _defaultMonotonic() => _stopwatch.elapsed;

  late final StreamSubscription<AuthEvent> _events;

  Database? _db;
  String? _dbTenant;
  Duration? _pausedAt;
  DateTime? _pausedAtWall;

  /// Bumped on every [SessionExpired], so a flow that awaited the network can tell
  /// whether the session ended meanwhile.
  int _expiries = 0;

  StaffAuthApi get _auth => _clients.auth;
  TokenManager get _tokens => _clients.tokens;

  /// The open tenant DB of the current (or last) session.
  Database? get database => _db;

  void _onAuthEvent(AuthEvent e) {
    if (isClosed) return;
    switch (e) {
      case SessionExpired(:final reason):
        _expiries++;
        unawaited(_forgetLanSecret());
        final s = state;
        if (s is AuthReady ||
            s is AuthLocked ||
            s is AuthMustChangePassword ||
            s is AuthStarting) {
          emit(AuthExpired(reason));
        }
    }
  }

  // ---------------------------------------------------------------- startup

  /// Restores the stored session. Refreshes proactively (the access token is
  /// memory-only), falls back to the cached claims when offline, and starts
  /// locked when a PIN is set. Any unexpected error (a secure-storage read, the
  /// DB open) ends in [AuthStartFailed], never a hang in [AuthStarting].
  Future<void> start() async {
    if (state is! AuthStarting) emit(const AuthStarting());
    try {
      await _start();
    } catch (_) {
      if (!isClosed && state is AuthStarting) emit(const AuthStartFailed());
    }
  }

  Future<void> _start() async {
    final rt = await _session.read();
    final user = await _session.user();
    final tenant = await _session.tenant();
    if (rt == null || user == null || tenant == null) {
      emit(const AuthSignedOut());
      return;
    }
    await _useTenantDb(tenant.id);
    if (await _session.mustChangePassword()) {
      emit(AuthMustChangePassword(user, tenant));
      return;
    }
    final expiries = _expiries;
    try {
      final access = await _tokens.ensureAccess();
      if (access == null) {
        if (_expiries == expiries) emit(const AuthExpired('invalid_token'));
        return;
      }
    } on NetworkException {
      // Offline: carry on with the cached claims; the next call refreshes.
    } on ApiException {
      // 5xx or similar on refresh: the session is kept, same as offline.
    }
    if (_expiries != expiries) return;
    await _becomeReady(user, tenant, lock: true);
  }

  // ---------------------------------------------------------------- login

  Future<AuthFailure?> login(String email, String password) async {
    final StaffSession s;
    try {
      s = await _auth.login(
        email.trim(),
        password,
        deviceName: await _deviceName(),
      );
    } catch (e) {
      return _failureOf(e);
    }

    try {
      final db = await _useTenantDb(s.tenant.id);

      // Review Focus 1: another user's unsent work blocks this login, before any
      // token or identity is stored.
      final owner = await _readKv(
        db,
        LocalTables.syncState,
        SyncStateKeys.userId,
      );
      final otherUser = owner != null && owner != s.user.id;
      if (otherUser && await _outboxFor(db).count() > 0) {
        await _revoke(s.tokens.refreshToken);
        final name = await _readKv(
          db,
          LocalTables.localPrefs,
          SessionPrefKeys.userDisplayName,
        );
        return AuthFailure.otherUserPending(name ?? '');
      }
      await _establish(s, db, userChanged: otherUser);
      return null;
    } catch (_) {
      return _abandon(s);
    }
  }

  /// A step after the server issued tokens failed: revoke them, drop anything
  /// stored locally, report `internal_error`.
  Future<AuthFailure> _abandon(StaffSession s) async {
    await _revoke(s.tokens.refreshToken);
    try {
      await _tokens.clear();
    } catch (_) {}
    return const AuthFailure.api('internal_error');
  }

  Future<AuthFailure?> signup({
    required String email,
    required String password,
    required String displayName,
    required String teacherName,
    required bool acceptTerms,
    String? phone,
  }) async {
    final StaffSession s;
    try {
      s = await _auth.signup(
        email: email.trim(),
        password: password,
        displayName: displayName.trim(),
        teacherName: teacherName.trim(),
        acceptTerms: acceptTerms,
        phone: phone,
      );
    } catch (e) {
      return _failureOf(e);
    }
    try {
      final db = await _useTenantDb(s.tenant.id);
      final owner = await _readKv(
        db,
        LocalTables.syncState,
        SyncStateKeys.userId,
      );
      await _establish(s, db, userChanged: owner != null && owner != s.user.id);
    } catch (_) {
      return _abandon(s);
    }
    return null;
  }

  Future<void> _establish(
    StaffSession s,
    Database db, {
    required bool userChanged,
  }) async {
    if (userChanged) {
      // The outbox is empty (checked); drop the previous user's synced view so the
      // feed is re-pulled with this user's permissions.
      await _resetForNewUser(db);
      await _pin.clear();
    }
    // Never carry one user's cached permissions over to another (or another
    // tenant): drop cached claims that are not this user's.
    final cached = await _session.claims();
    if (cached != null &&
        (cached.userId != s.user.id || cached.tenantId != s.tenant.id)) {
      await _session.clearClaims();
    }
    await _tokens.setSession(s.tokens);
    await _session.saveIdentity(s.user, s.tenant);
    await _session.setMustChangePassword(s.mustChangePassword);
    await _pin.resetFailures();
    await db.transaction((tx) async {
      await _writeKv(
        tx,
        LocalTables.syncState,
        SyncStateKeys.userId,
        s.user.id,
      );
      await _writeKv(
        tx,
        LocalTables.syncState,
        SyncStateKeys.tenantId,
        s.tenant.id,
      );
      await _writeKv(
        tx,
        LocalTables.localPrefs,
        SessionPrefKeys.userDisplayName,
        s.user.displayName,
      );
    });
    if (s.mustChangePassword) {
      emit(AuthMustChangePassword(s.user, s.tenant));
      return;
    }
    await _becomeReady(s.user, s.tenant, lock: false);
  }

  // ---------------------------------------------------------------- password

  /// `POST /auth/change-password`. A failure (including a `401` from this route) is
  /// returned, never treated as a session expiry; only a refused refresh expires.
  Future<AuthFailure?> changePassword({
    required String current,
    required String next,
  }) async {
    final rt = await _tokens.refreshToken();
    if (rt == null) return const AuthFailure.api('invalid_token');
    try {
      await _auth.changePassword(
        current: current,
        next: next,
        refreshToken: rt,
      );
    } catch (e) {
      return _failureOf(e);
    }
    await _session.setMustChangePassword(false);
    final user = await _session.user();
    final tenant = await _session.tenant();
    if (user != null &&
        tenant != null &&
        await _tokens.refreshToken() != null) {
      // Re-registers the push token: the server dropped this user's devices.
      await _becomeReady(user, tenant, lock: false);
    }
    return null;
  }

  /// `POST /auth/password-reset/request`. The API always answers `202` (no account
  /// enumeration); [AuthMailOff] when it sends no mail to anybody yet.
  Future<AuthFailure?> requestReset(String email) async {
    try {
      final mailed = await _auth.requestPasswordReset(email.trim());
      return mailed ? null : const AuthFailure.mailOff();
    } catch (e) {
      return _failureOf(e);
    }
  }

  // ---------------------------------------------------------------- logout

  /// Throws [OutboxNotEmpty] while commands are queued, unless [force]; a forced
  /// logout drops them (logged as `dropped`, ruling P3-6). Sends the device push
  /// token so this phone stops getting staff pushes. The server call is best-effort:
  /// offline, the local session is still cleared.
  Future<void> logout({bool force = false}) async {
    final db = _db;
    if (db != null) {
      final outbox = _outboxFor(db);
      final n = await outbox.count();
      if (n > 0) {
        if (!force) throw OutboxNotEmpty(n, await outbox.pending());
        await outbox.dropAllForLogout(_clock());
      }
    }
    final rt = await _tokens.refreshToken();
    if (rt != null) {
      try {
        await _auth.logout(rt, pushToken: await _session.pushToken());
      } catch (_) {
        // Offline or already revoked: the local session goes anyway.
      }
    }
    await _forgetLanSecret();
    await _tokens.clear();
    await _session.clearSession();
    await _pin.clear();
    emit(const AuthSignedOut());
  }

  // ---------------------------------------------------------------- PIN lock

  Future<PinResult> unlock(String pin) async {
    final s = state;
    if (s is! AuthLocked) throw StateError('not locked');
    final r = await _pin.verify(pin);
    switch (r) {
      case PinOk():
        emit(AuthReady(s.claims, s.user, s.tenant));
      case PinLockedOut():
        await _requirePassword();
      case PinWrong():
        break;
    }
    return r;
  }

  /// "Use my password instead" on the lock screen.
  Future<void> usePassword() => _requirePassword();

  /// Best effort: a storage failure must never block a logout or an expiry.
  Future<void> _forgetLanSecret() async {
    final clear = _clearLanSecret;
    if (clear == null) return;
    try {
      final tenant = _dbTenant ?? (await _session.tenant())?.id;
      if (tenant != null) await clear(tenant);
    } on Object {
      // Cleared on the next logout or expiry.
    }
  }

  Future<void> _requirePassword() async {
    await _forgetLanSecret();
    String? rt;
    try {
      rt = await _tokens.refreshToken();
    } catch (_) {}
    if (rt != null) await _revoke(rt, withPushToken: true);
    try {
      await _tokens.clear();
    } catch (_) {}
    emit(const AuthExpired(AuthExpired.pinLockedOut));
  }

  /// Call from the app lifecycle (Task 15 wires `AppLifecycleListener`).
  void appPaused() {
    if (state is AuthReady) {
      _pausedAt = _monotonic();
      _pausedAtWall = _clock();
    }
  }

  Future<void> appResumed() async {
    final pausedAt = _pausedAt;
    final pausedAtWall = _pausedAtWall;
    _pausedAt = null;
    _pausedAtWall = null;
    final s = state;
    if (s is! AuthReady) return;
    if (!PinLock.shouldLockAfter(
      pausedAt == null ? null : _monotonic() - pausedAt,
      wallElapsed: pausedAtWall == null
          ? null
          : _clock().difference(pausedAtWall),
    )) {
      return;
    }
    if (!await _pin.isSet()) return;
    if (state == s) emit(AuthLocked(s.claims, s.user, s.tenant));
  }

  // ---------------------------------------------------------------- helpers

  Future<void> _becomeReady(
    StaffUser user,
    TenantRef tenant, {
    required bool lock,
  }) async {
    final expiries = _expiries;
    final claims = await _fetchClaims(user, tenant);
    if (_expiries != expiries) return;
    await _registerPush();
    if (lock && await _pin.isSet()) {
      emit(AuthLocked(claims, user, tenant));
    } else {
      emit(AuthReady(claims, user, tenant));
    }
  }

  /// `/auth/me`, cached for offline starts. Offline without a cache: no role and no
  /// permissions until the next successful call.
  Future<Claims> _fetchClaims(StaffUser user, TenantRef tenant) async {
    try {
      final c = await _auth.me();
      await _session.saveClaims(c);
      return c;
    } catch (_) {
      Claims? cached;
      try {
        cached = await _session.claims();
      } catch (_) {}
      // Only this user's own cached claims; never another user's or tenant's.
      if (cached != null &&
          cached.userId == user.id &&
          cached.tenantId == tenant.id) {
        return cached;
      }
      return Claims(
        userId: user.id,
        tenantId: tenant.id,
        role: '',
        perms: const [],
      );
    }
  }

  Future<void> _registerPush() async {
    final token = await _session.pushToken();
    if (token == null) return;
    try {
      await _clients.devices.putPushToken(
        token,
        deviceName: await _deviceName(),
      );
    } catch (_) {
      // Best-effort; retried on the next login or FCM token refresh (Task 34).
    }
  }

  /// Revokes a refresh token on the server, best-effort. [withPushToken] also
  /// unregisters this device's pushes (PIN lockout: the user is signed out here);
  /// a refused login never sends it (the device stays registered for the user
  /// whose session it keeps).
  Future<void> _revoke(
    String refreshToken, {
    bool withPushToken = false,
  }) async {
    try {
      final push = withPushToken ? await _session.pushToken() : null;
      await _auth.logout(refreshToken, pushToken: push);
    } catch (_) {}
  }

  Future<Database> _useTenantDb(String tenantId) async {
    final current = _db;
    if (current != null && _dbTenant == tenantId && current.isOpen) {
      return current;
    }
    _db = null;
    _dbTenant = null;
    if (current != null && current.isOpen) await current.close();
    final r = await _openDb(tenantId);
    if (r.recoveredFromUnreadable) {
      await _writeKv(
        r.db,
        LocalTables.localPrefs,
        SessionPrefKeys.dbRecoveryNotice,
        jsonEncode({
          'at': _clock().millisecondsSinceEpoch,
          'lost': r.lostOutboxCount,
        }),
      );
    }
    _db = r.db;
    _dbTenant = tenantId;
    return r.db;
  }

  static Future<void> _resetForNewUser(Database db) =>
      db.transaction((tx) async {
        for (final t in kFeedTableNames) {
          await tx.delete(t);
        }
        await tx.delete(LocalTables.commandLog);
        await tx.delete(LocalTables.ackedCommands);
        await tx.delete(
          LocalTables.syncState,
          where: 'key IN (?, ?, ?)',
          whereArgs: [
            SyncStateKeys.cursor,
            SyncStateKeys.permsKey,
            SyncStateKeys.lastPullAt,
          ],
        );
      });

  static Future<String?> _readKv(
    DatabaseExecutor db,
    String table,
    String key,
  ) async {
    final rows = await db.query(
      table,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  static Future<void> _writeKv(
    DatabaseExecutor db,
    String table,
    String key,
    String value,
  ) => db.insert(table, {
    'key': key,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  static AuthFailure _failureOf(Object e) => switch (e) {
    ApiException(:final code) => AuthFailure.api(code),
    NetworkException() => const AuthFailure.network(),
    ArgumentError() => const AuthFailure.api('validation_failed'),
    _ => const AuthFailure.api('internal_error'),
  };

  @override
  Future<void> close() async {
    await _events.cancel();
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) await db.close();
    return super.close();
  }
}
