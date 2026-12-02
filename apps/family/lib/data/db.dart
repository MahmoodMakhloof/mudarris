import 'dart:io' show File;
import 'dart:typed_data';

import 'package:sqflite_sqlcipher/sqflite.dart';

import 'secure.dart';

export 'package:sqflite_sqlcipher/sqflite.dart'
    show ConflictAlgorithm, Database, DatabaseExecutor, DatabaseException;

export 'secure.dart';

const familyDbFileName = 'family.db';
const familySchemaVersion = 1;
const familyDbKeyName = 'db_key_family';

/// `prefs` key set when an unreadable DB was replaced (shown once, P4-15e).
const recoveryPrefKey = 'db_recovered';

Future<void> createFamilySchema(Database db, int version) async {
  for (final sql in const [
    '''CREATE TABLE keys(
      entry_id TEXT PRIMARY KEY, scope TEXT NOT NULL, student_id TEXT NOT NULL,
      student_name TEXT NOT NULL, tenant_id TEXT NOT NULL, tenant_name TEXT NOT NULL,
      group_id TEXT, added_at INTEGER NOT NULL,
      push_registered INTEGER NOT NULL DEFAULT 0)''',
    'CREATE UNIQUE INDEX keys_identity ON keys(tenant_id, student_id, scope)',
    '''CREATE TABLE child_groups(
      group_id TEXT PRIMARY KEY, display_name TEXT NOT NULL,
      manual INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0)''',
    '''CREATE TABLE http_cache(
      entry_id TEXT NOT NULL, path TEXT NOT NULL, etag TEXT, body TEXT NOT NULL,
      fetched_at INTEGER NOT NULL, PRIMARY KEY(entry_id, path))''',
    'CREATE TABLE seen_push(notification_id TEXT PRIMARY KEY, at INTEGER NOT NULL)',
    '''CREATE TABLE lan_credentials(
      entry_id TEXT PRIMARY KEY, body TEXT NOT NULL, fetched_at INTEGER NOT NULL)''',
    'CREATE TABLE prefs(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
  ]) {
    await db.execute(sql);
  }
}

Future<void> refuseFamilyDowngrade(Database db, int from, int to) =>
    throw StateError('family.db is v$from, app expects v$to');

abstract class DbOpener {
  Future<Database> open();

  /// Renames the file and its journal siblings to `<file>.unreadable-<epochMs>`.
  Future<String?> moveAside(int epochMs);
}

class FamilyDbResult {
  const FamilyDbResult({
    required this.db,
    required this.recoveredFromUnreadable,
    this.movedAsidePath,
  });
  final Database db;

  /// The old file was unreadable: moved aside, this is a fresh DB and every key
  /// is gone («يرجى إعادة مسح الأكواد»).
  final bool recoveredFromUnreadable;
  final String? movedAsidePath;
}

/// A DB file that exists but cannot be decrypted with the current key.
class UnreadableDatabaseException implements Exception {
  const UnreadableDatabaseException(this.path, this.cause);
  final String path;
  final Object cause;
  @override
  String toString() => 'UnreadableDatabaseException($path)';
}

/// SQLITE_NOTADB (26) or "not a database"; plus [UnreadableDatabaseException],
/// which [SqlCipherDbOpener] raises because sqflite_sqlcipher reports a wrong key
/// only as a bare `open_failed <path>`.
bool isUnreadableDbError(Object e) {
  if (e is UnreadableDatabaseException) return true;
  if (e is! DatabaseException) return false;
  final code = e.getResultCode();
  if (code != null && (code & 0xff) == 26) return true;
  return e.toString().toLowerCase().contains('not a database');
}

/// Opens the DB. Unreadable: renamed aside and opened fresh once (no loop); any
/// other error is rethrown untouched.
Future<FamilyDbResult> openFamilyDb(
  DbOpener o, {
  DateTime Function()? clock,
}) async {
  try {
    return FamilyDbResult(
      db: await _openAndProbe(o),
      recoveredFromUnreadable: false,
    );
  } catch (e) {
    if (!isUnreadableDbError(e)) rethrow;
  }
  final moved = await o.moveAside(
    (clock ?? DateTime.now)().millisecondsSinceEpoch,
  );
  final db = await _openAndProbe(o);
  await db.insert('prefs', {'key': recoveryPrefKey, 'value': '1'});
  return FamilyDbResult(
    db: db,
    recoveredFromUnreadable: true,
    movedAsidePath: moved,
  );
}

Future<bool> readRecoveryFlag(Database db) async => (await db.query(
  'prefs',
  where: 'key = ?',
  whereArgs: [recoveryPrefKey],
)).isNotEmpty;

Future<void> clearRecoveryFlag(Database db) =>
    db.delete('prefs', where: 'key = ?', whereArgs: [recoveryPrefKey]);

Future<Database> _openAndProbe(DbOpener o) async {
  final db = await o.open();
  try {
    await db.rawQuery('SELECT count(*) FROM sqlite_master');
    return db;
  } catch (_) {
    await db.close();
    rethrow;
  }
}

/// True when [path] exists, is non-empty and has no plaintext SQLite header.
Future<bool> isNonPlaintextDbFile(String path) async {
  final f = File(path);
  if (!await f.exists() || await f.length() == 0) return false;
  final raf = await f.open();
  try {
    final head = await raf.read(16);
    return !_hasHeader(head);
  } finally {
    await raf.close();
  }
}

bool _hasHeader(Uint8List head) {
  const h = 'SQLite format 3\u0000';
  if (head.length < 16) return false;
  for (var i = 0; i < 16; i++) {
    if (head[i] != h.codeUnitAt(i)) return false;
  }
  return true;
}

Future<String?> moveDbFilesAside(String path, int epochMs) async {
  final main = File(path);
  if (!await main.exists()) return null;
  final target = '$path.unreadable-$epochMs';
  for (final s in const ['-journal', '-wal', '-shm']) {
    final f = File('$path$s');
    if (await f.exists()) await f.rename('$target$s');
  }
  await main.rename(target);
  return target;
}

/// The device opener: SQLCipher keyed by 32 random bytes in secure storage under
/// `db_key_family`. A key-store error propagates and is never "unreadable".
class SqlCipherDbOpener implements DbOpener {
  SqlCipherDbOpener(this._keys, {String? directory}) : _directory = directory;
  final FlutterSecureKeyStore _keys;
  final String? _directory;

  Future<String> _path() async =>
      '${_directory ?? await getDatabasesPath()}/$familyDbFileName';

  @override
  Future<Database> open() async {
    final path = await _path();
    final key = await _keys.getOrCreate(familyDbKeyName);
    try {
      return await openDatabase(
        path,
        password: key.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        version: familySchemaVersion,
        onCreate: createFamilySchema,
        onDowngrade: refuseFamilyDowngrade,
      );
    } on DatabaseException catch (e) {
      // The plugin maps NOTADB to a bare `open_failed <path>`: classify by the
      // file (present, non-empty, not plaintext SQLite) = wrong key.
      if (e.isOpenFailedError() && await isNonPlaintextDbFile(path)) {
        throw UnreadableDatabaseException(path, e);
      }
      rethrow;
    }
  }

  @override
  Future<String?> moveAside(int epochMs) async =>
      moveDbFilesAside(await _path(), epochMs);
}
