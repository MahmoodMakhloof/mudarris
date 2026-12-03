import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Android options for every secure-storage use in the app (ruling P3-KEY):
/// `resetOnError: false`, so a value that fails to decrypt is never wiped; the
/// read throws instead.
const kSecureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);

/// String values in secure storage (device tokens, the DB key). Never logged.
abstract class SecureKv {
  /// Null only when the key is genuinely absent; a failure throws.
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);

  /// Every key held (not the values). A failure throws.
  Future<List<String>> keys();
}

class FlutterSecureKv implements SecureKv {
  FlutterSecureKv([FlutterSecureStorage? storage])
    : _s = storage ?? kSecureStorage;
  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
  @override
  Future<List<String>> keys() async => (await _s.readAll()).keys.toList();
}

/// An entry that is present but not a base64 32-byte key. Never replaced:
/// overwriting would orphan the data it protects.
class CorruptKeyException implements Exception {
  const CorruptKeyException(this.name);
  final String name;
  @override
  String toString() => 'CorruptKeyException($name)';
}

/// A 32-byte random key per name, created only when the entry is absent. A read
/// error propagates: it must never mint a key over an existing one (P3-KEY).
class FlutterSecureKeyStore {
  FlutterSecureKeyStore([SecureKv? kv]) : _kv = kv ?? FlutterSecureKv();
  static const keyLength = 32;
  final SecureKv _kv;
  final Map<String, Future<Uint8List>> _inFlight = {};

  Future<Uint8List> getOrCreate(String name) {
    final pending = _inFlight[name];
    if (pending != null) return pending;
    final f = _get(name).whenComplete(() {
      _inFlight.remove(name);
    });
    _inFlight[name] = f;
    return f;
  }

  Future<Uint8List> _get(String name) async {
    final stored = await _kv.read(name);
    if (stored != null) {
      Uint8List? bytes;
      try {
        bytes = base64Decode(stored);
      } on FormatException {
        bytes = null;
      }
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
}
