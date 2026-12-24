import 'package:sqflite_sqlcipher/sqflite.dart';

import 'tables.dart';

/// `PRAGMA user_version` of a tenant DB written by this build.
const schemaVersion = 3;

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
      // JSON of the server's `details` (plan-limit: resource, limit, used).
      'details TEXT, '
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

/// The table, its column indexes and the partial pending-command index of one feed table.
List<String> _feedTableStatements(FeedTableSpec s) => [
  _feedTableDdl(s),
  for (final c in s.indexColumns)
    'CREATE INDEX idx_${s.table}_${c.column} ON ${s.table} (${c.column})',
  // Partial: only local projections carry a command id (P3-7, P3-8).
  'CREATE INDEX idx_${s.table}_pending_cmd ON ${s.table} '
      '($kPendingCommandColumn) WHERE $kPendingCommandColumn IS NOT NULL',
];

/// Every statement of the current schema, in order. Generated from [kFeedTables] (P3-17).
List<String> schemaStatements() => [
  for (final s in kFeedTables) ..._feedTableStatements(s),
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

/// `onUpgrade` for every opener. Each version adds an `if (from < N)` step here,
/// never edits an earlier version's statements.
///
/// v2 adds the `tenant_billing_summary` feed table, v3 `class_days`, `expenses` and the title
/// of an invoice's extra. The feed only sends a row when it changes, so a step with a new table
/// or column also flags a feed reset: the next sync cycle pulls from cursor 0 and it is filled.
Future<void> upgradeSchema(Database db, int from, int to) async {
  Future<void> addTables(List<String> entities) async {
    for (final e in entities) {
      for (final sql in _feedTableStatements(feedTableFor(e)!)) {
        await db.execute(sql);
      }
    }
    await db.insert(LocalTables.syncState, {
      'key': SyncStateKeys.needsReset,
      'value': '1',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  if (from < 2) {
    // Rejection details (plan-limit numbers) for the sync status page.
    await db.execute('ALTER TABLE command_log ADD COLUMN details TEXT');
    await addTables(['tenant_billing_summary']);
  }
  if (from < 3) {
    await db.execute('ALTER TABLE invoice_adjustments ADD COLUMN title TEXT');
    await db.execute(
      'CREATE INDEX idx_invoice_adjustments_title ON invoice_adjustments (title)',
    );
    await addTables(['class_days', 'expenses']);
  }
}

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
