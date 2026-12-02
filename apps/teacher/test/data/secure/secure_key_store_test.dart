import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/secure/secure_key_store.dart';
import 'package:mudarris_teacher/data/secure/secure_kv.dart';

import '../../support/memory_kv.dart';

class _ReadFailed implements Exception {
  const _ReadFailed();
}

/// A Keystore that fails to decrypt (or is temporarily unavailable).
class _ThrowingKv extends MemoryKv {
  int reads = 0;
  @override
  Future<String?> read(String key) async {
    reads++;
    throw const _ReadFailed();
  }
}

/// flutter_secure_storage whose reads fail (e.g. Keystore decrypt error with
/// `resetOnError: false`).
class _FailingStorage extends FlutterSecureStorage {
  const _FailingStorage();
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw const _ReadFailed();
}

void main() {
  group('over flutter_secure_storage', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    test('creates 32 random bytes once and returns them again', () async {
      final store = FlutterSecureKeyStore();
      final a = await store.getOrCreate('db_key_t1');
      expect(a, hasLength(32));
      final b = await FlutterSecureKeyStore().getOrCreate('db_key_t1');
      expect(b, a);
      // Stored under exactly the given name (no SharedPreferences, no prefix).
      expect(await kSecureStorage.read(key: 'db_key_t1'), isNotNull);
    });

    test('ruling P3-KEY: Android storage never resets on error', () {
      expect(kSecureStorageOptions.android.toMap()['resetOnError'], 'false');
      expect(kSecureStorage.aOptions, same(kSecureStorageOptions.android));
      expect(kSecureStorage.iOptions, same(kSecureStorageOptions.ios));
    });
  });

  test('different names get different keys', () async {
    final store = FlutterSecureKeyStore(MemoryKv());
    final a = await store.getOrCreate('db_key_t1');
    final b = await store.getOrCreate('db_key_t2');
    expect(a, isNot(b));
  });

  test('concurrent first calls share one key', () async {
    final kv = MemoryKv();
    final store = FlutterSecureKeyStore(kv);
    final both = await Future.wait([
      store.getOrCreate('db_key_t1'),
      store.getOrCreate('db_key_t1'),
    ]);
    expect(both[0], both[1]);
    expect(kv.log, ['write db_key_t1']);
  });

  test('a read that throws does not create a new key', () async {
    final kv = _ThrowingKv();
    final store = FlutterSecureKeyStore(kv);
    await expectLater(
      store.getOrCreate('db_key_t1'),
      throwsA(isA<_ReadFailed>()),
    );
    expect(kv.reads, 1);
    expect(kv.log, isEmpty, reason: 'no write, no delete');
    // Not stuck in the single-flight map: a later call reads again.
    await expectLater(store.getOrCreate('db_key_t1'), throwsA(anything));
    expect(kv.reads, 2);
  });

  test(
    'a stored value that is not a 32-byte key is refused, not replaced',
    () async {
      for (final bad in ['AAAA', '%%%not base64%%%']) {
        final kv = MemoryKv()..values['db_key_t1'] = bad;
        await expectLater(
          FlutterSecureKeyStore(kv).getOrCreate('db_key_t1'),
          throwsA(isA<CorruptKeyException>()),
          reason: bad,
        );
        expect(kv.values['db_key_t1'], bad);
        expect(kv.log, isEmpty);
      }
    },
  );

  test('FlutterSecureKv uses the shared safe storage', () {
    expect(FlutterSecureKv().storage, same(kSecureStorage));
  });

  test(
    'FlutterSecureKv.read propagates errors instead of returning null',
    () async {
      await expectLater(
        FlutterSecureKv(const _FailingStorage()).read('session_refresh'),
        throwsA(isA<_ReadFailed>()),
      );
    },
  );

  test('a key store over a failing FlutterSecureKv makes no key', () async {
    await expectLater(
      FlutterSecureKeyStore(
        FlutterSecureKv(const _FailingStorage()),
      ).getOrCreate('db_key_t1'),
      throwsA(isA<_ReadFailed>()),
    );
  });
}
