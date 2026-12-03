import 'package:mudarris_family/data/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Host-test opener: plain SQLite (no encryption on the host). In memory when
/// [directory] is null, else `<directory>/family.db`.
class FfiDbOpener implements DbOpener {
  FfiDbOpener({this.directory});
  final String? directory;
  static bool _init = false;

  @override
  Future<Database> open() {
    if (!_init) {
      sqfliteFfiInit();
      _init = true;
    }
    final dir = directory;
    return databaseFactoryFfi.openDatabase(
      dir == null ? inMemoryDatabasePath : '$dir/$familyDbFileName',
      options: OpenDatabaseOptions(
        version: familySchemaVersion,
        onCreate: createFamilySchema,
        onDowngrade: refuseFamilyDowngrade,
        singleInstance: dir != null,
      ),
    );
  }

  @override
  Future<String?> moveAside(int epochMs) async => dir == null
      ? null
      : moveDbFilesAside('$directory/$familyDbFileName', epochMs);

  String? get dir => directory;
}

/// In-memory secure storage for tests.
class FakeSecureKv implements SecureKv {
  final map = <String, String>{};
  Object? readError;

  /// The next [delete] throws this once (then works again).
  Object? deleteErrorOnce;
  @override
  Future<String?> read(String key) async {
    final e = readError;
    if (e != null) throw e;
    return map[key];
  }

  @override
  Future<List<String>> keys() async => map.keys.toList();

  @override
  Future<void> write(String key, String value) async => map[key] = value;
  @override
  Future<void> delete(String key) async {
    final e = deleteErrorOnce;
    if (e != null) {
      deleteErrorOnce = null;
      throw e;
    }
    map.remove(key);
  }
}
