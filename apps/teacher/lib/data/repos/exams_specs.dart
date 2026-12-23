import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

const _createExams = 'create_exams';
const _runExams = 'run_exams';

/// `local_prefs` key prefix of the bank picks an exam was last given on this device
/// (the snapshot itself never travels in the feed).
const kExamPicksPrefix = 'exam_picks:';

/// `local_prefs` key prefix: set when this device sent `exam.regrade` for the exam.
/// A later `exam.set_questions` snapshot discards those fixes.
const kExamRegradedPrefix = 'exam_regraded:';

/// Fields that change which questions a student gets: frozen once the exam leaves
/// draft/ready (`LOCKED_FIELDS` in `apps/api/src/exams/exam.commands.ts`).
const kExamLockedFields = [
  'kind',
  'questionsPerStudent',
  'essaysPerStudent',
  'smartStudents',
  'bonusStudentIds',
  'shuffleQuestions',
  'shuffleOptions',
];

bool examEditable(String? status) => status == 'draft' || status == 'ready';

/// Command specs of the exams (strict contracts in
/// `apps/api/src/exams/exam.commands.ts`). `entity.delete {entity: 'exam'}` is the
/// [applyExamDelete] handler registered in `entityDeleteHandlers`.
final Map<String, CommandSpec> examSpecs = {
  'exam.create': const CommandSpec(
    type: 'exam.create',
    permission: _createExams,
    labelAr: 'إضافة امتحان',
    applyLocal: _applyCreate,
  ),
  'exam.patch': const CommandSpec(
    type: 'exam.patch',
    permission: _createExams,
    labelAr: 'تعديل امتحان',
    applyLocal: _applyPatch,
  ),
  'exam.set_questions': const CommandSpec(
    type: 'exam.set_questions',
    permission: _createExams,
    labelAr: 'تحديد أسئلة الامتحان',
    applyLocal: _applySetQuestions,
  ),
  'exam.set_status': const CommandSpec(
    type: 'exam.set_status',
    permission: _runExams,
    labelAr: 'تغيير حالة الامتحان',
    applyLocal: _applySetStatus,
  ),
  'exam.regrade': const CommandSpec(
    type: 'exam.regrade',
    permission: _createExams,
    labelAr: 'تصحيح مفتاح الإجابة',
    applyLocal: _applyRegrade,
  ),
};

/// The contract defaults of the `settings` keys.
Map<String, dynamic> _settingDefaults() => {
  'shuffleQuestions': false,
  'shuffleOptions': false,
  'allowBack': true,
  'questionsPerStudent': null,
  'essaysPerStudent': null,
  'participantStudentIds': <String>[],
  'smartStudents': <Map<String, dynamic>>[],
  'bonusStudentIds': <String>[],
  'showWrongAnswersStudentIds': <String>[],
  'essayGraders': <Map<String, dynamic>>[],
};

/// `smartStudents` with `hardCount` always present (null when omitted), like the
/// server stores it.
List<Map<String, dynamic>> _normalizeSmart(Object? v) => [
  for (final s in (v as List? ?? const []).cast<Map<String, dynamic>>())
    {'studentId': s['studentId'], 'hardCount': s['hardCount']},
];

Map<String, dynamic> _normalize(Map<String, dynamic> f) => {
  ...f,
  if (f['smartStudents'] != null)
    'smartStudents': _normalizeSmart(f['smartStudents']),
};

/// Feed `data` of an exam from an `exam.create` payload: no questions, status draft.
Map<String, dynamic> examDataFromCreate(Map<String, dynamic> p) {
  final now = DateTime.now().toUtc().toIso8601String();
  return {
    'id': p['id'],
    'groupId': p['groupId'],
    'kind': p['kind'],
    'title': p['title'],
    'subject': p['subject'],
    'term': p['term'],
    'examDate': p['examDate'],
    'durationMinutes': p['durationMinutes'],
    ..._settingDefaults(),
    ..._normalize(
      ((p['settings'] as Map?) ?? const {}).cast<String, dynamic>(),
    ),
    'status': 'draft',
    'questionsHash': null,
    'essaysHash': null,
    'questionCount': 0,
    'essayCount': 0,
    'bonusCount': 0,
    'marksPool': '0.00',
    'paperTotal': p['paperTotal'],
    'createdAt': now,
    'updatedAt': now,
  };
}

/// Idempotent. Never overwrites an authoritative row (`pending = 0`); an existing
/// pending row follows the latest command.
Future<void> _applyCreate(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final spec = feedTableFor('exams')!;
  final id = payload['id']! as String;
  final existing = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (existing.isNotEmpty && existing.first[kPendingColumn] != 1) return;
  await tx.insert(
    spec.table,
    spec.toRow(
      id,
      examDataFromCreate(payload),
      pending: true,
      pendingCommandId: commandId,
    ),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _applyPatch(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final fields = _normalize(
    (payload['fields']! as Map).cast<String, dynamic>(),
  );
  await _rewrite(tx, payload['id']! as String, commandId, (d) {
    if (d['status'] == 'deleted') return null;
    if (!examEditable(d['status'] as String?)) {
      // The server refuses a locked field's change; the repository checked it.
      for (final k in kExamLockedFields) {
        fields.remove(k);
      }
    }
    return {...d, ...fields};
  });
}

Future<void> _applySetStatus(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => _rewrite(tx, payload['examId']! as String, commandId, (d) {
  if (d['status'] == 'deleted') return null;
  return {...d, 'status': payload['status']};
});

/// Stores the picks on this device and projects the summary the bank rows give
/// (counts and the non-bonus marks pool). The hashes stay: only the server builds
/// the files, and the feed brings them.
Future<void> _applySetQuestions(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final examId = payload['examId']! as String;
  final picks = (payload['questions']! as List).cast<Map<String, dynamic>>();
  final bank = feedTableFor('question_bank')!;
  final types = <String, String>{};
  final marks = <String, String>{};
  for (final p in picks) {
    final rows = await tx.query(
      bank.table,
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [p['bankQuestionId']],
    );
    if (rows.isEmpty) continue;
    final d = bank.decodeData(rows.first);
    types[p['bankQuestionId']! as String] = d['type'] as String;
    marks[p['bankQuestionId']! as String] =
        (d['defaultMarks'] as String?) ?? '1.00';
  }
  var changed = false;
  await _rewrite(tx, examId, commandId, (d) {
    if (!examEditable(d['status'] as String?)) return null;
    changed = true;
    var pool = 0;
    var essays = 0;
    var bonus = 0;
    var count = 0;
    for (final p in picks) {
      final id = p['bankQuestionId']! as String;
      if (!types.containsKey(id)) continue;
      count++;
      if (types[id] == 'essay') essays++;
      if (p['bonus'] == true) {
        bonus++;
      } else {
        pool += Marks.parse((p['marks'] as String?) ?? marks[id]!).hundredths;
      }
    }
    return {
      ...d,
      'questionCount': count,
      'essayCount': essays,
      'bonusCount': bonus,
      'marksPool': Marks(pool).toWire(),
    };
  });
  if (!changed) return;
  await tx.insert(LocalTables.localPrefs, {
    'key': '$kExamPicksPrefix$examId',
    'value': jsonEncode(picks),
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

/// Only remembers that the exam was regraded from this device; the corrected key
/// lives in the server's snapshot, which no feed row carries.
Future<void> _applyRegrade(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => tx.insert(LocalTables.localPrefs, {
  'key': '$kExamRegradedPrefix${payload['examId']}',
  'value': '1',
}, conflictAlgorithm: ConflictAlgorithm.replace);

/// `entity.delete {entity: 'exam'}`: a soft delete (`status: deleted`), like the
/// server's; results stay.
Future<void> applyExamDelete(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => _rewrite(
  tx,
  payload['id']! as String,
  commandId,
  (d) => d['status'] == 'deleted' ? null : {...d, 'status': 'deleted'},
);

/// Rewrites a stored exam through [change] (null = leave it), keeping the index
/// columns in step. An authoritative row's pending marker stays 0 (acked clearing
/// must never drop a server row); a pending row follows [commandId].
Future<void> _rewrite(
  Transaction tx,
  String id,
  String commandId,
  Map<String, dynamic>? Function(Map<String, dynamic> data) change,
) async {
  final spec = feedTableFor('exams')!;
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
