import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Android options for every secure-storage use in the app (ruling P3-KEY).
///
/// The default `AndroidOptions` wrap values with an Android Keystore key
/// (RSA-OAEP key wrapping, AES-GCM data). `resetOnError: false`: a value that
/// fails to decrypt is never wiped by the plugin; the read throws instead, so a
/// transient Keystore failure cannot silently destroy the DB key, the refresh
/// token or the PIN record.
///
/// iOS (kept clean for later): `first_unlock_this_device`, readable by background
/// sync after the first unlock, never synced to iCloud or restored on another
/// device (the DB key must not travel without, or apart from, its DB).
// The name the coordinator's ruling uses for this shared option set.
// ignore: camel_case_types
abstract final class kSecureStorageOptions {
  static const android = AndroidOptions(resetOnError: false);
  static const ios = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );
}

/// The one flutter_secure_storage configuration the app uses: [FlutterSecureKv]
/// and, through it, `FlutterSecureKeyStore`.
const kSecureStorage = FlutterSecureStorage(
  aOptions: kSecureStorageOptions.android,
  iOptions: kSecureStorageOptions.ios,
);

/// String values in secure storage (session tokens, the PIN record, DB keys).
/// Never SharedPreferences, never logged.
abstract class SecureKv {
  /// The value, or null when the key is genuinely absent. A storage or decrypt
  /// failure throws; it is never reported as "absent".
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// [SecureKv] over flutter_secure_storage with [kSecureStorage]. Read errors
/// propagate (P3-KEY): treating them as "absent" would bypass the PIN lock and,
/// for the DB key, mint a new key over the old one.
class FlutterSecureKv implements SecureKv {
  FlutterSecureKv([FlutterSecureStorage? storage])
    : storage = storage ?? kSecureStorage;

  final FlutterSecureStorage storage;

  @override
  Future<String?> read(String key) => storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => storage.delete(key: key);
}
