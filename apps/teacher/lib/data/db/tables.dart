import 'dart:convert';

/// Column every feed table has: `1` = a local projection the server has not confirmed.
const kPendingColumn = 'pending';

/// The outbox `command_id` whose `applyLocal` wrote a `pending = 1` row (null for
/// server rows). Lets the applier drop acked projections once the cursor has passed
/// the batch `seq` (ledger P3-8 b) and drop a rejected command's rows (P3-7).
const kPendingCommandColumn = 'pending_command_id';

/// One indexed scalar copied out of the feed `data` into its own column.
class IndexColumn {
  const IndexColumn(this.column, this.field, {this.sqlType = 'TEXT'});

  /// SQL column name (snake_case).
  final String column;

  /// Key in the feed `data` (camelCase, as in `docs/SYNC_PROTOCOL.md` "Feed entities").
  final String field;

  /// Declared SQL type.
  final String sqlType;

  Object? extract(Map<String, dynamic> data) => _sqlScalar(data[field]);
}

/// One feed entity mirrored in a local table. Ledger P3-17: this registry is the
/// single source for the schema (Task 11) and the feed applier (Task 14).
class FeedTableSpec {
  const FeedTableSpec(
    this.entity, {
    this.idField = 'id',
    this.indexColumns = const [],
  }) : table = entity;

  /// Feed entity name (= server table name, see `kFeedEntities`).
  final String entity;

  /// Local table name (same as [entity]).
  final String table;

  /// The `data` key that carries the row id. The feed entry's own `id` is the
  /// authority when applying the feed; this is for local projections.
  final String idField;

  final List<IndexColumn> indexColumns;

  String idOf(Map<String, dynamic> data) => data[idField] as String;

  /// The full row: `id`, `data` (the whole feed `data` as JSON), the pending
  /// marker and every index column.
  Map<String, Object?> toRow(
    String id,
    Map<String, dynamic> data, {
    bool pending = false,
    String? pendingCommandId,
  }) => {
    'id': id,
    'data': jsonEncode(data),
    kPendingColumn: pending ? 1 : 0,
    kPendingCommandColumn: pendingCommandId,
    for (final c in indexColumns) c.column: c.extract(data),
  };

  /// The feed `data` of a stored row.
  Map<String, dynamic> decodeData(Map<String, Object?> row) =>
      (jsonDecode(row['data']! as String) as Map).cast<String, dynamic>();
}

/// Every feed table, in the order of `docs/SYNC_PROTOCOL.md` "Feed entities".
const List<FeedTableSpec> kFeedTables = [
  FeedTableSpec(
    'students',
    indexColumns: [
      IndexColumn('group_id', 'groupId'),
      IndexColumn('name', 'name'),
      IndexColumn('card_code', 'cardCode'),
      IndexColumn('status', 'status'),
      IndexColumn('deleted_at', 'deletedAt'),
      IndexColumn('family_id', 'familyId'),
    ],
  ),
  FeedTableSpec(
    'groups',
    indexColumns: [
      IndexColumn('status', 'status'),
      IndexColumn('sort_order', 'sortOrder', sqlType: 'INTEGER'),
    ],
  ),
  FeedTableSpec('lessons'),
  FeedTableSpec(
    'question_bank',
    indexColumns: [
      IndexColumn('lesson_id', 'lessonId'),
      IndexColumn('deleted_at', 'deletedAt'),
    ],
  ),
  FeedTableSpec(
    'exams',
    indexColumns: [
      IndexColumn('group_id', 'groupId'),
      IndexColumn('status', 'status'),
    ],
  ),
  FeedTableSpec(
    'exam_results',
    indexColumns: [
      IndexColumn('exam_id', 'examId'),
      IndexColumn('student_id', 'studentId'),
    ],
  ),
  // `id` is the tenant id.
  FeedTableSpec('teacher_profiles'),
  FeedTableSpec(
    'teacher_links',
    indexColumns: [IndexColumn('platform', 'platform')],
  ),
  FeedTableSpec(
    'attendance',
    indexColumns: [
      IndexColumn('student_id', 'studentId'),
      IndexColumn('group_id', 'groupId'),
      IndexColumn('date', 'date'),
    ],
  ),
  FeedTableSpec(
    'homework',
    indexColumns: [
      IndexColumn('student_id', 'studentId'),
      IndexColumn('group_id', 'groupId'),
      IndexColumn('date', 'date'),
    ],
  ),
  FeedTableSpec(
    'pending_registrations',
    indexColumns: [IndexColumn('submitted_at', 'submittedAt')],
  ),
  FeedTableSpec(
    'invoices',
    indexColumns: [
      IndexColumn('student_id', 'studentId'),
      IndexColumn('month', 'month'),
      IndexColumn('status', 'status'),
    ],
  ),
  FeedTableSpec(
    'invoice_adjustments',
    indexColumns: [
      IndexColumn('invoice_id', 'invoiceId'),
      IndexColumn('status', 'status'),
      // Schema v3: only the extras have one.
      IndexColumn('title', 'title'),
    ],
  ),
  FeedTableSpec(
    'billing_calendar',
    indexColumns: [IndexColumn('month', 'month')],
  ),
  // `id` = commandId of the payment.record (P3-8 a: projected with INSERT OR IGNORE).
  FeedTableSpec(
    'payment_events',
    indexColumns: [
      IndexColumn('invoice_id', 'invoiceId'),
      IndexColumn('student_id', 'studentId'),
      IndexColumn('kind', 'kind'),
      IndexColumn('effective_ts', 'effectiveTs'),
    ],
  ),
  // One row per student; the data has no `id`, the entry id is the student id.
  FeedTableSpec('student_credits', idField: 'studentId'),
  FeedTableSpec(
    'money_conflicts',
    indexColumns: [
      IndexColumn('student_id', 'studentId'),
      IndexColumn('status', 'status'),
    ],
  ),
  // Schema v2. One row, `id` = tenant id: plan, status and limits for offline.
  FeedTableSpec('tenant_billing_summary'),
  // Schema v3. One row per group and day that has something written or changed.
  FeedTableSpec(
    'class_days',
    indexColumns: [
      IndexColumn('group_id', 'groupId'),
      IndexColumn('date', 'date'),
      IndexColumn('plan', 'plan'),
      IndexColumn('new_date', 'newDate'),
    ],
  ),
  FeedTableSpec('expenses', indexColumns: [IndexColumn('date', 'date')]),
];

final Map<String, FeedTableSpec> _byEntity = {
  for (final s in kFeedTables) s.entity: s,
};

/// The spec for a feed entity, or null for an entity this client does not know.
FeedTableSpec? feedTableFor(String entity) => _byEntity[entity];

/// The wipe set of a feed reset (cursor 0): feed tables only, never local-only ones.
final List<String> kFeedTableNames = List.unmodifiable([
  for (final s in kFeedTables) s.table,
]);

/// Local-only tables (never touched by a feed reset).
abstract final class LocalTables {
  /// Commands not yet resolved, in send order (`seq`).
  static const outbox = 'outbox';

  /// Rejected, expired and quarantined commands, for the UI.
  static const commandLog = 'command_log';

  /// Applied commands and the batch `seq` that acked them (P3-8 b).
  static const ackedCommands = 'acked_commands';
  static const syncState = 'sync_state';
  static const examFiles = 'exam_files';
  static const examImages = 'exam_images';
  static const lanExamState = 'lan_exam_state';
  static const answerPhotos = 'answer_photos';
  static const whatsappTemplates = 'whatsapp_templates';
  static const localPrefs = 'local_prefs';
}

const List<String> kLocalTableNames = [
  LocalTables.outbox,
  LocalTables.commandLog,
  LocalTables.ackedCommands,
  LocalTables.syncState,
  LocalTables.examFiles,
  LocalTables.examImages,
  LocalTables.lanExamState,
  LocalTables.answerPhotos,
  LocalTables.whatsappTemplates,
  LocalTables.localPrefs,
];

/// Keys of `sync_state`. The cursor and `perms_key` are written in the same
/// transaction as the page they belong to.
abstract final class SyncStateKeys {
  static const cursor = 'cursor';
  static const permsKey = 'perms_key';
  static const userId = 'user_id';
  static const tenantId = 'tenant_id';
  static const lastPullAt = 'last_pull_at';

  /// Set when a page held a `ChangeOp.unknown`: the page was not applied and the
  /// cursor was not advanced; the app asks the user to update (Task 14 MUST b).
  static const updateRequired = 'update_required';

  /// Set the moment a flush rejected, expired or quarantined a command; deleted in the
  /// transaction that swaps in the reset feed. A failed fetch leaves it set, so the
  /// next sync cycle (or the next app start) retries the reset.
  static const needsReset = 'needs_reset';

  static const all = {
    cursor,
    permsKey,
    userId,
    tenantId,
    lastPullAt,
    updateRequired,
    needsReset,
  };
}

Object? _sqlScalar(Object? v) => switch (v) {
  null => null,
  final bool b => b ? 1 : 0,
  num() || String() => v,
  _ => jsonEncode(v),
};
