import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';

import '../../../data/secure/secure_kv.dart';

/// One live LAN secret version. [validUntil] is set only on a rotated-out
/// (previous) version: the end of its 24 h grace window.
class LanSecretEntry {
  const LanSecretEntry({
    required this.version,
    required this.secret,
    this.validUntil,
  });

  final int version;

  /// base64url, 32 bytes. Never log it.
  final String secret;
  final DateTime? validUntil;

  @override
  String toString() => 'LanSecretEntry(v$version)';
}

/// The tenant's LAN secret as stored on this device: the same shape as
/// `GET /exams/lan-secret` (docs/SYNC_PROTOCOL.md "LAN exam secret").
class LanSecrets {
  const LanSecrets({required this.current, this.previous});

  final LanSecretEntry current;
  final LanSecretEntry? previous;

  /// The live versions at [now], newest first: the current one, and the
  /// previous one while `now < validUntil`.
  List<LanSecretEntry> liveAt(DateTime now) => [
    current,
    if (previous != null &&
        previous!.validUntil != null &&
        now.isBefore(previous!.validUntil!))
      previous!,
  ];

  List<int> versionsAt(DateTime now) => [
    for (final e in liveAt(now)) e.version,
  ];

  Map<String, Object?> toJson() => {
    'current': {'version': current.version, 'secret': current.secret},
    'previous': previous == null
        ? null
        : {
            'version': previous!.version,
            'secret': previous!.secret,
            'validUntil': previous!.validUntil?.toUtc().toIso8601String(),
          },
  };

  static LanSecrets? tryParse(String raw) {
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final c = m['current'] as Map<String, dynamic>;
      final p = m['previous'] as Map<String, dynamic>?;
      return LanSecrets(
        current: LanSecretEntry(
          version: c['version'] as int,
          secret: c['secret'] as String,
        ),
        previous: p == null
            ? null
            : LanSecretEntry(
                version: p['version'] as int,
                secret: p['secret'] as String,
                validUntil: DateTime.parse(p['validUntil'] as String).toUtc(),
              ),
      );
    } on Object {
      return null;
    }
  }
}

/// The server answered without `secret` (the caller lacks `run_exams`).
class LanSecretUnavailable implements Exception {
  const LanSecretUnavailable();

  @override
  String toString() => 'LanSecretUnavailable';
}

/// Where the LAN secret comes from; [ApiLanSecretFetcher] is the real one.
abstract interface class LanSecretFetcher {
  Future<LanSecretInfo> fetch();
}

class ApiLanSecretFetcher implements LanSecretFetcher {
  const ApiLanSecretFetcher(this._api);

  final ExamFilesApi _api;

  @override
  Future<LanSecretInfo> fetch() => _api.lanSecret();
}

/// The tenant's LAN secret in secure storage under `lan_secret_<tenantId>`.
/// Revoking a kiosk's access means rotating the secret: the next [save] of the
/// server's answer replaces it, and the rotated-out version stays valid for
/// 24 h (the server's `previous.validUntil`).
class LanSecretStore {
  LanSecretStore(this._kv, this.tenantId);

  final SecureKv _kv;
  final String tenantId;

  String get key => 'lan_secret_$tenantId';

  /// Null when nothing (or something unreadable) is stored. A storage failure
  /// throws.
  Future<LanSecrets?> read() async {
    final raw = await _kv.read(key);
    return raw == null ? null : LanSecrets.tryParse(raw);
  }

  /// Stores the server's answer as is. Throws [LanSecretUnavailable] for an
  /// answer without secrets, leaving what is stored untouched.
  Future<LanSecrets> save(LanSecretInfo info) async {
    final cur = info.current.secret;
    if (cur == null) throw const LanSecretUnavailable();
    final prev = info.previous;
    final prevUntil = prev?.validUntil;
    final secrets = LanSecrets(
      current: LanSecretEntry(version: info.current.version, secret: cur),
      previous: prev == null || prev.secret == null || prevUntil == null
          ? null
          : LanSecretEntry(
              version: prev.version,
              secret: prev.secret!,
              validUntil: DateTime.parse(prevUntil).toUtc(),
            ),
    );
    await _kv.write(key, jsonEncode(secrets.toJson()));
    return secrets;
  }

  Future<void> clear() => _kv.delete(key);
}
