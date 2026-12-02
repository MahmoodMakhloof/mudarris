// Host-test implementation of DbOpener (Task 11). sqflite_common_ffi is a dev
// dependency, so this lives under test/ and later tasks import it from here.
//
// Plain SQLite: no encryption on the host. The encryption itself is checked on a
// device (see the Task 11 report, "Device-only check").
import 'package:mudarris_teacher/data/db/db_opener.dart';
import 'package:mudarris_teacher/data/db/schema.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FfiDbOpener implements DbOpener {
  /// With [directory] null every open is a fresh, private in-memory database
  /// (`inMemoryDatabasePath`, `singleInstance: false`), and [moveAside] is a no-op.
  /// With a [directory] the file is `<directory>/mudarris_<tenantId>.db`.
  FfiDbOpener({this.directory});

  final String? directory;

  static bool _initialised = false;

  @override
  Future<Database> open(String tenantId) {
    if (!_initialised) {
      sqfliteFfiInit();
      _initialised = true;
    }
    final dir = directory;
    final path = dir == null
        ? inMemoryDatabasePath
        : tenantDbPath(dir, tenantId);
    return databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: createSchema,
        onUpgrade: upgradeSchema,
        onDowngrade: refuseDowngrade,
        singleInstance: dir != null,
      ),
    );
  }

  @override
  Future<String?> moveAside(String tenantId, int epochMs) async {
    final dir = directory;
    if (dir == null) return null;
    return moveDbFilesAside(tenantDbPath(dir, tenantId), epochMs);
  }
}
