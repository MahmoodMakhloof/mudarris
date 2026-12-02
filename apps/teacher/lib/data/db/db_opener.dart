import 'dart:io' show File;
import 'dart:typed_data';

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
    this.movedAsidePath,
  });

  final Database db;

  /// The old file could not be read (SQLCipher key gone, e.g. after a backup
  /// restore): it was moved aside and this is a fresh, empty DB (cursor 0).
  /// Show the one-time notice (Review Focus 5, P3-22).
  final bool recoveredFromUnreadable;

  /// Unsent commands lost with the old file, when they could be counted. When the
  /// key is gone the outbox cannot be read, so this is null ("غير معروف").
  final int? lostOutboxCount;

  /// Where the unreadable file went (`<file>.unreadable-<epochMs>`), when
  /// [recoveredFromUnreadable] and there was a file to move.
  final String? movedAsidePath;
}

/// A tenant DB file that exists but cannot be decrypted with the current key.
/// Thrown by [SqlCipherDbOpener] for sqflite_sqlcipher's bare `open_failed`.
class UnreadableDatabaseException implements Exception {
  const UnreadableDatabaseException(this.path, this.cause);
  final String path;
  final Object cause;

  @override
  String toString() => 'UnreadableDatabaseException($path)';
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
///
/// Also [UnreadableDatabaseException]: on device, sqflite_sqlcipher 3.4.1 reports
/// a wrong key only as `open_failed <path>` (no code, no text), and
/// [SqlCipherDbOpener] classifies that from the file itself.
bool isUnreadableDbError(Object e) {
  if (e is UnreadableDatabaseException) return true;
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
  } catch (e) {
    // Key-store errors, I/O errors, downgrades: rethrown, the file is untouched.
    if (!isUnreadableDbError(e)) rethrow;
  }
  final epochMs = (clock ?? DateTime.now)().millisecondsSinceEpoch;
  final movedTo = await o.moveAside(tenantId, epochMs);
  return DbOpenResult(
    db: await _openAndProbe(o, tenantId),
    recoveredFromUnreadable: true,
    // The file was undecryptable, so its outbox could not be counted.
    lostOutboxCount: null,
    movedAsidePath: movedTo,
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

const _sqliteHeader = 'SQLite format 3\u0000';

/// True when [path] exists, is non-empty and is not a plaintext SQLite file
/// (no `SQLite format 3\0` header): i.e. an encrypted or foreign file that the
/// current key could not open.
Future<bool> isNonPlaintextDbFile(String path) async {
  final f = File(path);
  if (!await f.exists()) return false;
  if (await f.length() == 0) return false;
  final raf = await f.open();
  try {
    final head = await raf.read(16);
    return !_startsWithHeader(head);
  } finally {
    await raf.close();
  }
}

bool _startsWithHeader(Uint8List head) {
  if (head.length < 16) return false;
  for (var i = 0; i < 16; i++) {
    if (head[i] != _sqliteHeader.codeUnitAt(i)) return false;
  }
  return true;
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
    // A key-store read error propagates from here: it is never "unreadable".
    final key = await _keys.getOrCreate('db_key_$tenantId');
    try {
      return await _openFn(path, password: _hex(key), version: schemaVersion);
    } on DatabaseException catch (e) {
      // sqflite_sqlcipher 3.4.1 turns SQLITE_NOTADB into a bare
      // `open_failed <path>` (Android handleException, iOS .m), so classify by
      // the file: present, non-empty and not plaintext SQLite = wrong key.
      if (e.isOpenFailedError() && await isNonPlaintextDbFile(path)) {
        throw UnreadableDatabaseException(path, e);
      }
      rethrow;
    }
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
  onDowngrade: refuseDowngrade,
);

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
