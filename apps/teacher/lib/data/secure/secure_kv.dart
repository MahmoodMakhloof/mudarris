import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// String values in secure storage (session tokens, the PIN hash). Never
/// SharedPreferences, never logged.
abstract class SecureKv {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// [SecureKv] over flutter_secure_storage (Android Keystore wrapped). A value
/// that cannot be decrypted (Keystore wiped, restored backup) reads as missing.
class FlutterSecureKv implements SecureKv {
  FlutterSecureKv([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      // Undecryptable entry: treat as absent rather than crash at startup.
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}
