import 'package:sqflite_sqlcipher/sqflite.dart';

import 'tables.dart';

/// `PRAGMA user_version` of a tenant DB written by this build.
const schemaVersion = 1;

String _feedTableDdl(FeedTableSpec s) {
  final cols = [
    'id TEXT PRIMARY KEY',
    'data TEXT NOT NULL',
    '$kPendingColumn INTEGER NOT NULL DEFAULT 0',
    '$kPendingCommandColumn TEXT',
    for (final c in s.indexColumns) '${c.column} ${c.sqlType}',
  ];
  return 'CREATE TABLE ${s.table} (${cols.join(', ')})';
}

/// Local-only tables. `outbox` and `command_log` columns are the brief's (with
/// `outbox.type`, `payload` and `created_at` NOT NULL), plus
/// `outbox.raw_status`, `last_error` and `last_attempt_at` so a command whose result
/// status this build does not recognise can be counted and quarantined instead of
/// looping (Task 14 MUST a). The 90-day expiry (P3-5: never `payment.record`) runs
/// on `created_at`, sent or not.
const List<String> _localDdl = [
  'CREATE TABLE outbox ('
      'seq INTEGER PRIMARY KEY AUTOINCREMENT, '
      'command_id TEXT UNIQUE NOT NULL, '
      'type TEXT NOT NULL, '
      'payload TEXT NOT NULL, '
      'client_ts TEXT, '
      'created_at INTEGER NOT NULL, '
      'sent_at INTEGER NULL, '
      'attempts INTEGER DEFAULT 0, '
      'quarantined INTEGER DEFAULT 0, '
      'raw_status TEXT NULL, '
      'last_error TEXT NULL, '
      'last_attempt_at INTEGER NULL)',
  'CREATE TABLE command_log ('
      'command_id TEXT PRIMARY KEY, '
      'type TEXT, '
      'payload TEXT, '
      'status TEXT, '
      'code TEXT, '
      'message TEXT, '
      'at INTEGER, '
      'acknowledged INTEGER DEFAULT 0)',
  'CREATE TABLE acked_commands ('
      'command_id TEXT PRIMARY KEY, '
      'type TEXT NOT NULL, '
      'ack_seq INTEGER NOT NULL, '
      'acked_at INTEGER NOT NULL)',
  'CREATE INDEX idx_acked_commands_ack_seq ON acked_commands (ack_seq)',
  'CREATE TABLE sync_state (key TEXT PRIMARY KEY, value TEXT)',
  'CREATE TABLE exam_files ('
      'hash TEXT PRIMARY KEY, '
      'exam_id TEXT, '
      'set_name TEXT, '
      'body TEXT, '
      'fetched_at INTEGER)',
  'CREATE TABLE exam_images ('
      'exam_id TEXT, '
      'image_id TEXT, '
      'bytes BLOB, '
      'PRIMARY KEY (exam_id, image_id))',
  // `data` holds the per `<studentId>|<attempt>` revision map (P3-26 g).
  'CREATE TABLE lan_exam_state (exam_id TEXT PRIMARY KEY, data TEXT)',
  'CREATE TABLE answer_photos ('
      'photo_id TEXT PRIMARY KEY, '
      'exam_id TEXT, '
      'student_id TEXT, '
      'bytes BLOB, '
      'content_type TEXT, '
      'uploaded INTEGER DEFAULT 0)',
  'CREATE TABLE whatsapp_templates (id TEXT PRIMARY KEY, data TEXT)',
  'CREATE TABLE local_prefs (key TEXT PRIMARY KEY, value TEXT)',
];

/// Every statement of schema v1, in order. Generated from [kFeedTables] (P3-17).
List<String> schemaStatements() => [
  for (final s in kFeedTables) ...[
    _feedTableDdl(s),
    for (final c in s.indexColumns)
      'CREATE INDEX idx_${s.table}_${c.column} ON ${s.table} (${c.column})',
    // Partial: only local projections carry a command id (P3-7, P3-8).
    'CREATE INDEX idx_${s.table}_pending_cmd ON ${s.table} '
        '($kPendingCommandColumn) WHERE $kPendingCommandColumn IS NOT NULL',
  ],
  ..._localDdl,
];

/// `onCreate` for every opener.
Future<void> createSchema(Database db, int version) async {
  final batch = db.batch();
  for (final sql in schemaStatements()) {
    batch.execute(sql);
  }
  await batch.commit(noResult: true);
}

/// `onUpgrade` for every opener. v1 is the first version: nothing to migrate yet.
/// Later versions add `if (from < N)` steps here, never edit v1's statements.
Future<void> upgradeSchema(Database db, int from, int to) async {}

/// The file was written by a newer build (`user_version` > [schemaVersion]).
/// Never opened, never migrated down: the data stays as it is.
class SchemaDowngradeException implements Exception {
  const SchemaDowngradeException(this.fileVersion, this.appVersion);
  final int fileVersion;
  final int appVersion;

  @override
  String toString() =>
      'SchemaDowngradeException(file v$fileVersion, app v$appVersion)';
}

/// `onDowngrade` for every opener.
Future<void> refuseDowngrade(Database db, int from, int to) =>
    throw SchemaDowngradeException(from, to);
