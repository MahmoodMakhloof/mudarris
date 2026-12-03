import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:mudarris_api/mudarris_api.dart';

import 'lan_secret_store.dart';

/// The LAN server's tenant proof and student login (docs/LAN_EXAM_PROTOCOL.md).
///
/// Login is challenge-response so that a student's ticket (a per-student derived
/// key) never travels over the plain-HTTP hotspot: the server issues a single-use
/// [issueChallenge] nonce, the kiosk answers with `lanAuthResponse(ticket, ...)`,
/// and [verifyLogin] recomputes the ticket from the tenant secret.
class LanAuth {
  LanAuth({
    required LanSecrets secrets,
    required this.tenantId,
    DateTime Function()? now,
    Random? random,
  }) : _secrets = secrets,
       _now = now ?? DateTime.now,
       _random = random ?? Random.secure();

  /// A nonce is valid for this long after it was issued.
  static const nonceTtl = Duration(seconds: 60);

  /// Outstanding nonces; the oldest is evicted beyond this.
  static const maxOutstanding = 200;

  final String tenantId;
  LanSecrets _secrets;
  final DateTime Function() _now;
  final Random _random;

  /// nonce -> issued at, oldest first.
  final LinkedHashMap<String, DateTime> _nonces = LinkedHashMap();

  /// Swaps in a freshly fetched secret (after a rotation) without dropping the
  /// outstanding nonces.
  void updateSecrets(LanSecrets secrets) => _secrets = secrets;

  /// The versions answered now, newest first.
  List<int> get versions => _secrets.versionsAt(_now());

  /// How many nonces are waiting for a login (expired ones are not counted).
  int get outstanding {
    _dropExpired();
    return _nonces.length;
  }

  LanSecretEntry? _entry(int version) {
    for (final e in _secrets.liveAt(_now())) {
      if (e.version == version) return e;
    }
    return null;
  }

  /// `lanProof(secret_v, v, nonce)`, or null for a version the server does not
  /// answer (`404 unknown_version`).
  String? proof(String nonce, int version) {
    final e = _entry(version);
    if (e == null) return null;
    try {
      return lanProof(secretB64url: e.secret, version: version, nonce: nonce);
    } on FormatException {
      return null;
    }
  }

  void _dropExpired() {
    final cutoff = _now().subtract(nonceTtl);
    // Oldest first: stop at the first still-valid one.
    while (_nonces.isNotEmpty && !_nonces.values.first.isAfter(cutoff)) {
      _nonces.remove(_nonces.keys.first);
    }
  }

  /// A fresh single-use nonce: 16 random bytes, base64url without padding
  /// (22 chars). Valid for [nonceTtl]; at most [maxOutstanding] wait at once.
  String issueChallenge() {
    _dropExpired();
    final nonce = base64Url
        .encode([for (var i = 0; i < 16; i++) _random.nextInt(256)])
        .replaceAll('=', '');
    _nonces[nonce] = _now();
    while (_nonces.length > maxOutstanding) {
      _nonces.remove(_nonces.keys.first);
    }
    return nonce;
  }

  /// Checks a family kiosk's login answer. The nonce is consumed whatever the
  /// outcome. False for an unknown or expired nonce, an unknown version, or a
  /// response that is not the `lanAuthResponse` of the student's ticket.
  bool verifyLogin({
    required String studentId,
    required int version,
    required String nonce,
    required String deviceId,
    required String examId,
    required String response,
  }) {
    final issued = _nonces.remove(nonce);
    if (issued == null || !_now().isBefore(issued.add(nonceTtl))) return false;
    final e = _entry(version);
    if (e == null) return false;
    try {
      final ticket = lanTicket(
        secretB64url: e.secret,
        version: version,
        studentId: studentId,
      );
      final expected = lanAuthResponse(
        ticketHex: ticket,
        examId: examId,
        nonce: nonce,
        deviceId: deviceId,
      );
      return constantTimeEquals(expected, response.toLowerCase());
    } on FormatException {
      return false;
    }
  }
}
