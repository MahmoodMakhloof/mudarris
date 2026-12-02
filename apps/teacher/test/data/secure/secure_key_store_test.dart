import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/secure/secure_key_store.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('creates 32 random bytes once and returns them again', () async {
    final store = FlutterSecureKeyStore();
    final a = await store.getOrCreate('db_key_t1');
    expect(a, hasLength(32));
    final b = await FlutterSecureKeyStore().getOrCreate('db_key_t1');
    expect(b, a);
    // Stored under exactly the given name (no SharedPreferences, no prefix).
    final raw = await const FlutterSecureStorage().read(key: 'db_key_t1');
    expect(raw, isNotNull);
  });

  test('different names get different keys', () async {
    final store = FlutterSecureKeyStore();
    final a = await store.getOrCreate('db_key_t1');
    final b = await store.getOrCreate('db_key_t2');
    expect(a, isNot(b));
  });

  test('concurrent first calls share one key', () async {
    final store = FlutterSecureKeyStore();
    final both = await Future.wait([
      store.getOrCreate('db_key_t1'),
      store.getOrCreate('db_key_t1'),
    ]);
    expect(both[0], both[1]);
  });

  test('a stored value of the wrong length is replaced', () async {
    FlutterSecureStorage.setMockInitialValues({'db_key_t1': 'AAAA'});
    final k = await FlutterSecureKeyStore().getOrCreate('db_key_t1');
    expect(k, hasLength(32));
  });
}
