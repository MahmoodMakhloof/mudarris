import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

const _createExams = 'create_exams';

/// `local_prefs` key prefix of a lesson alias: the id a `lesson.create` sent, mapped
/// to the canonical lesson the server kept (R15). The outbox payloads that still
/// name the alias are never edited, so their projection resolves it through here.
const kLessonAliasPrefix = 'lesson_alias:';

/// Command specs of the lessons and question bank (strict contracts in
/// `apps/api/src/lessons/lesson.commands.ts` and
/// `apps/api/src/exams/question.commands.ts`). `entity.delete` for a lesson or a
/// question is the [applyLessonDelete] / [applyQuestionDelete] handler registered in
/// `entityDeleteHandlers`.
final Map<String, CommandSpec> questionBankSpecs = {
  'lesson.create': const CommandSpec(
    type: 'lesson.create',
    permission: _createExams,
    labelAr: 'إضافة درس',
    applyLocal: _applyLessonCreate,
    onResult: _rekeyLesson,
  ),
  'lesson.patch': const CommandSpec(
    type: 'lesson.patch',
    permission: _createExams,
    labelAr: 'تعديل درس',
    applyLocal: _applyLessonPatch,
  ),
  'question.create': const CommandSpec(
    type: 'question.create',
    permission: _createExams,
    labelAr: 'إضافة سؤال',
    applyLocal: _applyQuestionCreate,
  ),
  'question.patch': const CommandSpec(
    type: 'question.patch',
    permission: _createExams,
    labelAr: 'تعديل سؤال',
    applyLocal: _applyQuestionPatch,
  ),
};

/// Feed `data` of a lesson from a `lesson.create` payload.
Map<String, dynamic> lessonDataFromCreate(Map<String, dynamic> p) => {
  'id': p['id'],
  'subject': p['subject'],
  'stage': p['stage'],
  'gradeYear': p['gradeYear'],
  'term': p['term'],
  'name': p['name'],
  'sortOrder': p['sortOrder'] ?? 0,
};

/// Feed `data` of a question from a `question.create` payload; the contract
/// defaults stand in for the fields the payload leaves out.
Map<String, dynamic> questionDataFromCreate(Map<String, dynamic> p) => {
  'id': p['id'],
  'subject': p['subject'],
  'stage': p['stage'],
  'gradeYear': p['gradeYear'],
  'term': p['term'],
  'lessonId': p['lessonId'],
  'type': p['type'],
  'text': p['text'],
  'textAr': p['textAr'],
  'imageId': p['imageId'],
  'optionCount': p['optionCount'],
  'options': p['options'],
  'optionsAr': p['optionsAr'],
  'optionsInImage': p['optionsInImage'] ?? false,
  'correctOptions': p['correctOptions'],
  'acceptedAnswers': p['acceptedAnswers'],
  'explanation': p['explanation'],
  'explanationImageId': p['explanationImageId'],
  'difficulty': p['difficulty'],
  'tags': p['tags'] ?? const <String>[],
  'defaultMarks': p['defaultMarks'] ?? '1.00',
  'timesUsed': 0,
  'deletedAt': null,
  'updatedAt': DateTime.now().toUtc().toIso8601String(),
};

/// The canonical lesson id of [id]: its alias target when a `lesson.create` was
/// deduplicated onto an existing lesson, else [id] itself.
Future<String> resolveLessonAlias(DatabaseExecutor ex, String id) async {
  final rows = await ex.query(
    LocalTables.localPrefs,
    columns: ['value'],
    where: 'key = ?',
    whereArgs: ['$kLessonAliasPrefix$id'],
  );
  return rows.isEmpty ? id : rows.first['value']! as String;
}

String _naturalKey(Map<String, dynamic> d) => [
  (d['subject'] as String).toLowerCase(),
  d['stage'],
  d['gradeYear'] ?? '',
  d['term'] ?? '',
  (d['name'] as String).toLowerCase(),
].join('|');

/// Idempotent. Never inserts a lesson whose natural key an authoritative row
/// (`pending = 0`) already holds, and never overwrites an authoritative row; an
/// existing pending row follows the latest command.
Future<void> _applyLessonCreate(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final spec = feedTableFor('lessons')!;
  final id = payload['id']! as String;
  final data = lessonDataFromCreate(payload);
  final existing = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (existing.isNotEmpty && existing.first[kPendingColumn] != 1) return;
  if (existing.isEmpty) {
    final key = _naturalKey(data);
    final rows = await tx.query(spec.table, where: '$kPendingColumn = 0');
    if (rows.any((r) => _naturalKey(spec.decodeData(r)) == key)) return;
  }
  await tx.insert(
    spec.table,
    spec.toRow(id, data, pending: true, pendingCommandId: commandId),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _applyLessonPatch(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final fields = (payload['fields']! as Map).cast<String, dynamic>();
  final id = await resolveLessonAlias(tx, payload['id']! as String);
  await _rewrite(tx, 'lessons', id, commandId, (d) => {...d, ...fields});
}

/// `lesson.create` answered `applied` with `data.canonicalId` (R15, ledger P3-9):
/// the server kept an existing lesson with the same natural key and aliased the
/// client's id to it. Re-keys the local lesson row to the canonical id, re-points
/// its local questions, and remembers the alias for the commands still queued.
Future<void> _rekeyLesson(
  Transaction tx,
  Map<String, dynamic> payload,
  CommandResult result,
) async {
  final canonical = result.data?['canonicalId'];
  final old = payload['id'];
  if (canonical is! String || old is! String || canonical == old) return;
  await tx.insert(LocalTables.localPrefs, {
    'key': '$kLessonAliasPrefix$old',
    'value': canonical,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  final lessons = feedTableFor('lessons')!;
  final mine = await tx.query(lessons.table, where: 'id = ?', whereArgs: [old]);
  if (mine.isNotEmpty) {
    final theirs = await tx.query(
      lessons.table,
      where: 'id = ?',
      whereArgs: [canonical],
    );
    if (theirs.isNotEmpty) {
      // The server's copy wins; ours was only the projection of this command.
      await tx.delete(lessons.table, where: 'id = ?', whereArgs: [old]);
    } else {
      final data = {...lessons.decodeData(mine.first), 'id': canonical};
      await tx.update(
        lessons.table,
        lessons.toRow(
          canonical,
          data,
          pending: mine.first[kPendingColumn] == 1,
          pendingCommandId: mine.first[kPendingCommandColumn] as String?,
        ),
        where: 'id = ?',
        whereArgs: [old],
      );
    }
  }
  await _repointQuestions(tx, old, canonical);
}

/// Every local question of lesson [from] now belongs to [to] (`null` clears it).
Future<void> _repointQuestions(Transaction tx, String from, String? to) async {
  final spec = feedTableFor('question_bank')!;
  final rows = await tx.query(
    spec.table,
    where: 'lesson_id = ?',
    whereArgs: [from],
  );
  for (final r in rows) {
    final data = {...spec.decodeData(r), 'lessonId': to};
    await tx.update(
      spec.table,
      spec.toRow(
        r['id']! as String,
        data,
        pending: r[kPendingColumn] == 1,
        pendingCommandId: r[kPendingCommandColumn] as String?,
      ),
      where: 'id = ?',
      whereArgs: [r['id']],
    );
  }
}

Future<void> _applyQuestionCreate(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final spec = feedTableFor('question_bank')!;
  final id = payload['id']! as String;
  final existing = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (existing.isNotEmpty && existing.first[kPendingColumn] != 1) return;
  final data = questionDataFromCreate(payload);
  final lesson = data['lessonId'];
  if (lesson is String) data['lessonId'] = await resolveLessonAlias(tx, lesson);
  await tx.insert(
    spec.table,
    spec.toRow(id, data, pending: true, pendingCommandId: commandId),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _applyQuestionPatch(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final fields = {...(payload['fields']! as Map).cast<String, dynamic>()};
  final lesson = fields['lessonId'];
  if (lesson is String) {
    fields['lessonId'] = await resolveLessonAlias(tx, lesson);
  }
  await _rewrite(tx, 'question_bank', payload['id']! as String, commandId, (d) {
    if (d['deletedAt'] != null) return null;
    return {...d, ...fields};
  });
}

/// `entity.delete {entity: 'lesson'}`: a hard delete, like the server's; the id may
/// be an alias. Its questions lose the lesson, as on the server (`SET NULL`).
Future<void> applyLessonDelete(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final id = await resolveLessonAlias(tx, payload['id']! as String);
  final spec = feedTableFor('lessons')!;
  await tx.delete(spec.table, where: 'id = ?', whereArgs: [id]);
  await _repointQuestions(tx, id, null);
}

/// `entity.delete {entity: 'question'}`: a soft delete (`deletedAt` set), like the
/// server's. Already deleted stays as it is.
Future<void> applyQuestionDelete(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => _rewrite(
  tx,
  'question_bank',
  payload['id']! as String,
  commandId,
  (d) => d['deletedAt'] != null
      ? null
      : {...d, 'deletedAt': DateTime.now().toUtc().toIso8601String()},
);

/// Rewrites a stored row of [entity] through [change] (null = leave it), keeping
/// the index columns in step. An authoritative row's pending marker stays 0 (acked
/// clearing must never drop a server row); a pending row follows [commandId].
Future<void> _rewrite(
  Transaction tx,
  String entity,
  String id,
  String commandId,
  Map<String, dynamic>? Function(Map<String, dynamic> data) change,
) async {
  final spec = feedTableFor(entity)!;
  final rows = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (rows.isEmpty) return;
  final next = change(spec.decodeData(rows.first));
  if (next == null) return;
  final pending = rows.first[kPendingColumn] == 1;
  await tx.update(
    spec.table,
    {
      ...spec.toRow(id, next, pending: pending),
      kPendingCommandColumn: pending
          ? commandId
          : rows.first[kPendingCommandColumn],
    },
    where: 'id = ?',
    whereArgs: [id],
  );
}
