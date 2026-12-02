import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Random secret keys kept in secure storage. Never logged, never in SharedPreferences.
abstract class SecureKeyStore {
  /// The 32-byte key stored under [name], created from `Random.secure()` on first use.
  Future<Uint8List> getOrCreate(String name);
}

/// [SecureKeyStore] over flutter_secure_storage. On Android the default
/// `AndroidOptions` wrap the value with an Android Keystore key (RSA-OAEP key
/// wrapping, AES-GCM data). A value that cannot be decrypted (Keystore wiped, app
/// restored from a backup) reads as missing, so a new key is made and the old DB
/// becomes unreadable: `openTenantDb` then recovers (Review Focus 5).
class FlutterSecureKeyStore implements SecureKeyStore {
  FlutterSecureKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const keyLength = 32;

  final FlutterSecureStorage _storage;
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
    final stored = await _storage.read(key: name);
    if (stored != null) {
      final bytes = _tryDecode(stored);
      if (bytes != null && bytes.length == keyLength) return bytes;
    }
    final rnd = Random.secure();
    final key = Uint8List.fromList(
      List<int>.generate(keyLength, (_) => rnd.nextInt(256)),
    );
    await _storage.write(key: name, value: base64Encode(key));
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
