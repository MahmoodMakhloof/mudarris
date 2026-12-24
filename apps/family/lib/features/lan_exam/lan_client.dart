import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/keyring_store.dart';
import '../../data/secure.dart';
import 'lan_credentials_store.dart';
import 'lan_discovery.dart';

enum VerifyKind {
  /// The server proved it holds the tenant secret, with this version.
  verified,

  /// Nothing to verify with (no credentials or no unused challenge).
  unverified,

  /// A wrong proof or a wrong tenant: not the teacher's server. Final.
  failed,

  /// The server knows none of the versions the phone holds.
  unknownVersion,

  /// A network error, timeout or server error: says nothing about the server.
  unreachable,
}

class VerifyResult {
  const VerifyResult._(this.kind, [this.version]);
  const VerifyResult.verified(int version)
    : this._(VerifyKind.verified, version);

  static const unverified = VerifyResult._(VerifyKind.unverified);
  static const failed = VerifyResult._(VerifyKind.failed);
  static const unknownVersion = VerifyResult._(VerifyKind.unknownVersion);
  static const unreachable = VerifyResult._(VerifyKind.unreachable);

  final VerifyKind kind;

  /// The version that verified; set only for [VerifyKind.verified].
  final int? version;

  @override
  bool operator ==(Object other) =>
      other is VerifyResult && other.kind == kind && other.version == version;
  @override
  int get hashCode => Object.hash(kind, version);
  @override
  String toString() => 'VerifyResult(${kind.name}${version ?? ''})';
}

enum LoginKind {
  session,
  awaitingApproval,
  badTicket,
  examNotRunning,
  rateLimited,

  /// `403 on_paper`: the teacher marked this student as sitting on paper.
  onPaper,

  /// `403 blocked`.
  blocked,

  /// `403 already_submitted`.
  alreadySubmitted,

  /// `403 already_in_exam`: another device holds the session, and the teacher
  /// did not answer in time.
  alreadyInExam,

  /// `403 rejected`: the teacher said no to the request this phone was waiting for.
  rejected,
}

class LoginResult {
  const LoginResult._(this.kind, {this.examUrl, this.sessionToken});
  const LoginResult.badTicket() : this._(LoginKind.badTicket);
  const LoginResult.examNotRunning() : this._(LoginKind.examNotRunning);
  const LoginResult.rateLimited() : this._(LoginKind.rateLimited);
  const LoginResult.onPaper() : this._(LoginKind.onPaper);
  const LoginResult.blocked() : this._(LoginKind.blocked);
  const LoginResult.alreadySubmitted() : this._(LoginKind.alreadySubmitted);
  const LoginResult.alreadyInExam() : this._(LoginKind.alreadyInExam);
  const LoginResult.rejected() : this._(LoginKind.rejected);
  const LoginResult.awaitingApproval() : this._(LoginKind.awaitingApproval);
  const LoginResult.session({
    required Uri examUrl,
    required String sessionToken,
  }) : this._(LoginKind.session, examUrl: examUrl, sessionToken: sessionToken);

  final LoginKind kind;

  /// Absolute URL of the exam page (the server's `examUrl` on its base).
  final Uri? examUrl;
  final String? sessionToken;

  @override
  String toString() => 'LoginResult(${kind.name})';
}

/// The server answered something the protocol does not allow.
class LanProtocolException implements Exception {
  const LanProtocolException(this.message);
  final String message;
  @override
  String toString() => 'LanProtocolException($message)';
}

/// A random UUID per install in secure storage. It identifies this phone to the
/// LAN server only; it is not the family device token.
class LanDeviceId {
  LanDeviceId(this._kv);
  static const storageKey = 'lan_device_id';
  final SecureKv _kv;

  Future<String> get() async {
    final stored = await _kv.read(storageKey);
    if (stored != null && stored.isNotEmpty) return stored;
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    final id =
        '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
    await _kv.write(storageKey, id);
    return id;
  }
}

/// Talks to the teacher's LAN exam server: verifies it knows the tenant secret,
/// then logs the student in with a challenge-response. The ticket never leaves
/// the phone (P4-16AUTH).
class LanClient {
  LanClient({
    required http.Client http,
    required LanCredentialsStore store,
    required LanDeviceId deviceId,
    bool Function(String host)? allowHost,
    Future<void> Function(Duration)? delay,
    this.timeout = const Duration(seconds: 6),
    this.maxWait = const Duration(minutes: 10),
  }) : _http = http,
       _store = store,
       _deviceId = deviceId,
       _allowHost = allowHost ?? isPrivateIpv4,
       _delay = delay ?? Future<void>.delayed;

  final http.Client _http;
  final LanCredentialsStore _store;
  final LanDeviceId _deviceId;
  final bool Function(String host) _allowHost;
  final Future<void> Function(Duration) _delay;
  final Duration timeout;

  /// Longest an approval wait may last before login gives up.
  final Duration maxWait;

  void _check(LanServer s) {
    if (!_allowHost(s.ip)) {
      throw LanProtocolException('host not allowed: ${s.ip}');
    }
  }

  /// Checks the server holds the tenant secret. Takes a single-use challenge
  /// for [version] (default: the newest held); on `unknown_version` falls back
  /// to the next older version in the credentials.
  Future<VerifyResult> verify(
    LanServer s, {
    required String entryId,
    int? version,
  }) async {
    _check(s);
    final tenant = await _store.tenantId(entryId);
    if (tenant == null) return VerifyResult.unverified; // never fetched
    if (tenant != s.tenantId) return VerifyResult.failed;
    final versions = await _store.challengeVersions(entryId);
    final order = [
      for (final v in versions)
        if (version == null || v <= version) v,
    ];
    if (order.isEmpty) return VerifyResult.unverified;
    for (final v in order) {
      final ch = await _store.takeChallenge(entryId, v);
      if (ch == null) continue;
      final http.Response r;
      try {
        r = await _http
            .get(
              s.base.replace(
                path: '/api/lan-proof',
                queryParameters: {'nonce': ch.nonce, 'version': '$v'},
              ),
            )
            .timeout(timeout);
      } on Exception {
        return VerifyResult.unreachable; // incl. timeouts
      }
      if (r.statusCode == 404 && _errorCode(r) == 'unknown_version') {
        continue;
      }
      // Anything but an answer is no evidence of a fake server.
      if (r.statusCode != 200) return VerifyResult.unreachable;
      final j = _json(r);
      if (j == null) return VerifyResult.failed;
      final proof = j['proof'];
      final ok =
          j['tenantId'] == s.tenantId &&
          j['version'] == v &&
          proof is String &&
          constantTimeEquals(proof, ch.proof);
      return ok ? VerifyResult.verified(v) : VerifyResult.failed;
    }
    return VerifyResult.unknownVersion;
  }

  /// Logs in with `GET /auth/challenge` then `POST /auth`. A `202` waits
  /// `pollAfterMs` and runs both steps again (nonces are single use), until a
  /// terminal answer, [maxWait], or [isCancelled]. Network failures throw.
  ///
  /// [version] is the ticket version [verify] succeeded with: exactly that one
  /// is used, with no fallback. Without it (a confirmed-unverified server) the
  /// newest version is tried and one older version on a `401`.
  Future<LoginResult> login(
    LanServer s,
    KeyEntry entry, {
    int? version,
    void Function(bool otherPhone)? onAwaitingApproval,
    bool Function()? isCancelled,
  }) async {
    _check(s);
    final held = await _store.ticketVersions(entry.entryId);
    final versions = version != null
        ? (held.contains(version) ? [version] : <int>[])
        : held.take(2).toList();
    if (versions.isEmpty) return const LoginResult.badTicket();
    final deviceId = await _deviceId.get();
    var waited = Duration.zero;
    var waiting = false;
    var vi = 0; // index into versions; moves on a 401

    // The teacher has to say yes: tells the page, sleeps, and says whether to ask again.
    Future<bool> wait(Duration delay, {required bool otherPhone}) async {
      onAwaitingApproval?.call(otherPhone);
      waiting = true;
      waited += delay;
      if (waited > maxWait || (isCancelled?.call() ?? false)) return false;
      await _delay(delay);
      return !(isCancelled?.call() ?? false);
    }

    while (true) {
      final ticketVersion = versions[vi];
      final ticket = await _store.ticket(entry.entryId, ticketVersion);
      if (ticket == null) return const LoginResult.badTicket();
      final nonce = await _nonce(s);
      final r = await _http
          .post(
            s.base.replace(path: '/auth'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'studentId': entry.studentId,
              'ticketVersion': ticketVersion,
              'deviceId': deviceId,
              'nonce': nonce,
              'response': lanAuthResponse(
                ticketHex: ticket,
                examId: s.examId,
                nonce: nonce,
                deviceId: deviceId,
              ),
              // A repeat of a request already made: a teacher who refused it is not asked again.
              if (waiting) 'waiting': true,
            }),
          )
          .timeout(timeout);
      switch (r.statusCode) {
        case 200:
          final j = _json(r);
          final token = j?['session'];
          final url = j?['examUrl'];
          if (token is! String || url is! String) {
            throw const LanProtocolException('bad session body');
          }
          return LoginResult.session(
            examUrl: s.base.resolve(url),
            sessionToken: token,
          );
        case 202:
          final ms = (_json(r)?['pollAfterMs'] as num?)?.toInt() ?? 2000;
          final delay = Duration(milliseconds: ms.clamp(500, 30000));
          if (!await wait(delay, otherPhone: false)) {
            return const LoginResult.awaitingApproval();
          }
        case 401:
          // An older ticket version may be the one the server still holds.
          if (vi + 1 < versions.length) {
            vi++;
          } else {
            return const LoginResult.badTicket();
          }
        case 403:
          // The other phone may be dead: the teacher sees this request and can let the student carry on here.
          final code = _errorCode(r);
          if (code == 'already_in_exam' &&
              await wait(const Duration(seconds: 3), otherPhone: true)) {
            continue;
          }
          // The protocol's six 403 bodies; an unknown one is the safe
          // "not running" (the student just waits and retries).
          return switch (code) {
            'on_paper' => const LoginResult.onPaper(),
            'blocked' => const LoginResult.blocked(),
            'already_submitted' => const LoginResult.alreadySubmitted(),
            'already_in_exam' => const LoginResult.alreadyInExam(),
            'rejected' => const LoginResult.rejected(),
            _ => const LoginResult.examNotRunning(),
          };
        case 429:
          return const LoginResult.rateLimited();
        default:
          throw LanProtocolException('auth status ${r.statusCode}');
      }
    }
  }

  Future<String> _nonce(LanServer s) async {
    final r = await _http
        .get(s.base.replace(path: '/auth/challenge'))
        .timeout(timeout);
    final n = r.statusCode == 200 ? (_json(r)?['nonce']) : null;
    if (n is! String || n.isEmpty) {
      throw LanProtocolException('challenge status ${r.statusCode} ');
    }
    return n;
  }

  static Map<String, dynamic>? _json(http.Response r) {
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  static String? _errorCode(http.Response r) => _json(r)?['error'] as String?;
}
