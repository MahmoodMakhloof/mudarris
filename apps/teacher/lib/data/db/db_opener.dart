import 'dart:io' show File;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../secure/secure_key_store.dart';
import 'schema.dart';

/// Opens (creating it on first use) the database of one tenant. One file per tenant:
/// another tenant on the same phone opens another file under another key.
abstract class DbOpener {
  Future<Database> open(String tenantId);

  /// Renames the tenant's file (and its journal siblings) to
  /// `<file>.unreadable-<epochMs>`. Returns the new path, or null when there was
  /// no file to move.
  Future<String?> moveAside(String tenantId, int epochMs);
}

class DbOpenResult {
  const DbOpenResult({
    required this.db,
    required this.recoveredFromUnreadable,
    this.lostOutboxCount,
  });

  final Database db;

  /// The old file could not be read (SQLCipher key gone, e.g. after a backup
  /// restore): it was moved aside and this is a fresh, empty DB (cursor 0).
  /// Show the one-time notice (Review Focus 5, P3-22).
  final bool recoveredFromUnreadable;

  /// Unsent commands lost with the old file, when they could be counted. When the
  /// key is gone the outbox cannot be read, so this is null ("غير معروف").
  final int? lostOutboxCount;
}

final _tenantIdPattern = RegExp(r'^[A-Za-z0-9_-]+$');

/// `mudarris_<tenantId>.db`. Refuses anything that is not a plain id, so a tenant
/// id can never point outside the databases directory.
String tenantDbFileName(String tenantId) {
  if (!_tenantIdPattern.hasMatch(tenantId)) {
    throw ArgumentError.value(tenantId, 'tenantId', 'not a plain id');
  }
  return 'mudarris_$tenantId.db';
}

String tenantDbPath(String directory, String tenantId) =>
    '$directory/${tenantDbFileName(tenantId)}';

/// SQLITE_NOTADB (26): "file is not a database". This is what SQLCipher reports for
/// a wrong or missing key, and SQLite for a file that is not a database at all.
bool isUnreadableDbError(Object e) {
  if (e is! DatabaseException) return false;
  final code = e.getResultCode();
  if (code != null && (code & 0xff) == 26) return true;
  return e.toString().toLowerCase().contains('not a database');
}

/// Opens the tenant DB. If it cannot be read, it is renamed
/// `*.unreadable-<epochMs>` and a fresh DB is opened in its place, once: a second
/// failure is rethrown (no loop). Any other error is rethrown untouched.
Future<DbOpenResult> openTenantDb(
  DbOpener o,
  String tenantId, {
  DateTime Function()? clock,
}) async {
  try {
    return DbOpenResult(
      db: await _openAndProbe(o, tenantId),
      recoveredFromUnreadable: false,
    );
  } on DatabaseException catch (e) {
    if (!isUnreadableDbError(e)) rethrow;
  }
  final epochMs = (clock ?? DateTime.now)().millisecondsSinceEpoch;
  await o.moveAside(tenantId, epochMs);
  return DbOpenResult(
    db: await _openAndProbe(o, tenantId),
    recoveredFromUnreadable: true,
    // The file was undecryptable, so its outbox could not be counted.
    lostOutboxCount: null,
  );
}

/// SQLCipher may only notice a wrong key on the first read, so read once here.
Future<Database> _openAndProbe(DbOpener o, String tenantId) async {
  final db = await o.open(tenantId);
  try {
    await db.rawQuery('SELECT count(*) FROM sqlite_master');
    return db;
  } catch (_) {
    await db.close();
    rethrow;
  }
}

/// Moves `path` and its `-journal`, `-wal` and `-shm` siblings to
/// `<path>.unreadable-<epochMs>[suffix]`. Returns the new main path, or null if
/// `path` does not exist.
Future<String?> moveDbFilesAside(String path, int epochMs) async {
  final main = File(path);
  if (!await main.exists()) return null;
  final target = '$path.unreadable-$epochMs';
  for (final suffix in const ['-journal', '-wal', '-shm']) {
    final f = File('$path$suffix');
    if (await f.exists()) await f.rename('$target$suffix');
  }
  await main.rename(target);
  return target;
}

typedef SqlCipherOpenFn =
    Future<Database> Function(
      String path, {
      required String password,
      required int version,
    });

/// The device opener: SQLCipher, keyed by 32 random bytes kept in secure storage
/// under `db_key_<tenantId>`. The key is never logged.
class SqlCipherDbOpener implements DbOpener {
  SqlCipherDbOpener(
    this._keys, {
    String? directory,
    @visibleForTesting SqlCipherOpenFn? openFn,
  }) : _directory = directory,
       _openFn = openFn ?? _openSqlCipher;

  final SecureKeyStore _keys;
  final String? _directory;
  final SqlCipherOpenFn _openFn;

  Future<String> _path(String tenantId) async =>
      tenantDbPath(_directory ?? await getDatabasesPath(), tenantId);

  @override
  Future<Database> open(String tenantId) async {
    final path = await _path(tenantId);
    final key = await _keys.getOrCreate('db_key_$tenantId');
    return _openFn(path, password: _hex(key), version: schemaVersion);
  }

  @override
  Future<String?> moveAside(String tenantId, int epochMs) async =>
      moveDbFilesAside(await _path(tenantId), epochMs);
}

Future<Database> _openSqlCipher(
  String path, {
  required String password,
  required int version,
}) => openDatabase(
  path,
  password: password,
  version: version,
  onCreate: createSchema,
  onUpgrade: upgradeSchema,
);

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
