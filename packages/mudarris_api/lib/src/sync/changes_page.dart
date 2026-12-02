import '../http/api_exception.dart';

enum ChangeOp {
  /// `data` is the full current view: replace the local row.
  upsert,

  /// `data` is null: remove the local row.
  delete,

  /// An op this client does not know. The client must NOT apply any of the page and
  /// must NOT advance the cursor: it holds at its cursor and asks the user to update
  /// the app (skipping it would lose the change for good). Unknown *entity* names are
  /// different: those entries are skipped and the cursor advances.
  unknown,
}

/// One compacted feed entry: the latest state of `(entity, id)`.
class Change {
  const Change({
    required this.seq,
    required this.entity,
    required this.id,
    required this.op,
    this.data,
  });

  factory Change.fromJson(Map<String, dynamic> json) => Change(
    seq: json['seq'] as int,
    entity: json['entity'] as String,
    id: json['id'] as String,
    op: switch (json['op']) {
      'upsert' => ChangeOp.upsert,
      'delete' => ChangeOp.delete,
      _ => ChangeOp.unknown,
    },
    data: (json['data'] as Map?)?.cast<String, dynamic>(),
  );

  final int seq;

  /// The server table name (see `kFeedEntities`); unknown names are skipped.
  final String entity;
  final String id;
  final ChangeOp op;
  final Map<String, dynamic>? data;
}

/// One `GET /sync/changes` page. Store [next] and [permsKey] atomically with the applied rows.
class ChangesPage {
  const ChangesPage({
    required this.changes,
    required this.next,
    required this.hasMore,
    required this.permsKey,
  });

  factory ChangesPage.fromJson(Map<String, dynamic> json) => ChangesPage(
    changes: [
      for (final c in json['changes'] as List)
        Change.fromJson((c as Map).cast<String, dynamic>()),
    ],
    next: json['next'] as int,
    hasMore: json['hasMore'] as bool,
    permsKey: json['permsKey'] as String,
  );

  final List<Change> changes;

  /// The next cursor (the tenant head when [hasMore] is false).
  final int next;
  final bool hasMore;

  /// Opaque role+permissions key; when it changes, reset the cursor to 0.
  final String permsKey;
}

/// `409 cursor_ahead`: the cursor is past the server head. Reset to cursor 0 and re-pull
/// (drop synced rows, keep the outbox).
class CursorAheadException extends ApiException {
  const CursorAheadException({required this.after, required super.message})
    : super(status: 409, code: 'cursor_ahead');

  /// The cursor that was refused.
  final int after;
}
