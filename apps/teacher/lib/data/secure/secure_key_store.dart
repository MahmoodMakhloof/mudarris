import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'secure_kv.dart';

/// Random secret keys kept in secure storage. Never logged, never in SharedPreferences.
abstract class SecureKeyStore {
  /// The 32-byte key stored under [name], created from `Random.secure()` only
  /// when the entry is genuinely absent. A read error propagates.
  Future<Uint8List> getOrCreate(String name);
}

/// A stored entry that is not a base64 32-byte key. Not replaced: overwriting it
/// would make the data it protects unrecoverable for good.
class CorruptKeyException implements Exception {
  const CorruptKeyException(this.name);
  final String name;

  @override
  String toString() => 'CorruptKeyException($name)';
}

/// [SecureKeyStore] over [SecureKv] (by default [FlutterSecureKv] with
/// `resetOnError: false`, ruling P3-KEY).
///
/// - absent entry: a new key is made and written;
/// - read throws (Keystore unavailable, decrypt failure): the error propagates;
///   no key is made and the DB is not touched;
/// - entry present but not a 32-byte key: [CorruptKeyException].
///
/// When the Keystore entry is really gone (e.g. app data restored from a backup
/// without its Keystore), the entry reads as absent, a new key is made, the old
/// DB is undecryptable and `openTenantDb` recovers (Review Focus 5).
class FlutterSecureKeyStore implements SecureKeyStore {
  FlutterSecureKeyStore([SecureKv? kv]) : _kv = kv ?? FlutterSecureKv();

  static const keyLength = 32;

  final SecureKv _kv;
  final Map<String, Future<Uint8List>> _inFlight = {};

  @override
  Future<Uint8List> getOrCreate(String name) {
    // Single-flight: two first callers must not write two different keys.
    final pending = _inFlight[name];
    if (pending != null) return pending;
    // Block body: `remove` returns this very future, and whenComplete would wait on it.
    final f = _getOrCreate(name).whenComplete(() {
      _inFlight.remove(name);
    });
    _inFlight[name] = f;
    return f;
  }

  Future<Uint8List> _getOrCreate(String name) async {
    final stored = await _kv.read(name);
    if (stored != null) {
      final bytes = _tryDecode(stored);
      if (bytes == null || bytes.length != keyLength) {
        throw CorruptKeyException(name);
      }
      return bytes;
    }
    final rnd = Random.secure();
    final key = Uint8List.fromList(
      List<int>.generate(keyLength, (_) => rnd.nextInt(256)),
    );
    await _kv.write(name, base64Encode(key));
    return key;
  }

  static Uint8List? _tryDecode(String s) {
    try {
      return base64Decode(s);
    } on FormatException {
      return null;
    }
  }
}
