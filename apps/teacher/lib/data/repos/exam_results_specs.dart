import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

const _gradeExams = 'grade_exams';
const _createExams = 'create_exams';

/// Command specs of the result commands (strict contracts in
/// `apps/api/src/exams/{essay,result}.commands.ts`). `exam_results` is a
/// server-derived cache: the projections below only show the effect early, the feed
/// row replaces them. Every projection is idempotent (absolute values, no deltas
/// from a counter) and never creates a row except a paper sheet.
final Map<String, CommandSpec> examResultSpecs = {
  // Written by the LAN exam server (SubmissionSink). The server derives the
  // result; nothing is projected locally, the feed row arrives later.
  'exam_result.submit': const CommandSpec(
    type: 'exam_result.submit',
    permission: 'run_exams',
    labelAr: 'تسليم طالب في الامتحان',
    applyLocal: _applySubmit,
  ),
  'essay.grade': const CommandSpec(
    type: 'essay.grade',
    permission: _gradeExams,
    labelAr: 'تصحيح سؤال مقالي',
    applyLocal: _applyGrade,
  ),
  'exam_result.set_bonus': const CommandSpec(
    type: 'exam_result.set_bonus',
    permission: _gradeExams,
    labelAr: 'درجة إضافية',
    applyLocal: _applyBonus,
  ),
  'exam_result.approve': const CommandSpec(
    type: 'exam_result.approve',
    permission: _createExams,
    labelAr: 'اعتماد النتايج',
    applyLocal: _applyApprove,
  ),
  'exam_result.record_paper': const CommandSpec(
    type: 'exam_result.record_paper',
    permission: _gradeExams,
    labelAr: 'تسجيل ورقة امتحان',
    applyLocal: _applyPaper,
  ),
};

Future<void> _applySubmit(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {}

int _h(Object? v) => v == null ? 0 : Marks.parse(v as String).hundredths;

/// The server's `deriveResult` totals from the parts: `score = auto + essay`,
/// `bonus = earned + manual`, `effective = clamp(score + bonus, 0, total)`,
/// `percentage = effective / total` half-up in hundredths of a percent.
Map<String, dynamic> recomputeTotals(Map<String, dynamic> d) {
  final total = _h(d['totalMarks']);
  final score = _h(d['autoScore']) + _h(d['essayScore']);
  final bonus = _h(d['bonusEarned']) + _h(d['manualBonus']);
  final raw = score + bonus;
  final eff = raw < 0 ? 0 : (raw > total ? total : raw);
  final pct = total <= 0 || eff <= 0
      ? 0
      : (eff * 10000 * 2 + total) ~/ (2 * total);
  return {
    ...d,
    'score': Marks(score).toWire(),
    'bonus': Marks(bonus).toWire(),
    'effectiveScore': Marks(eff).toWire(),
    'percentage': Marks(pct).toWire(),
  };
}

Future<void> _applyGrade(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => _rewrite(
  tx,
  p['examId']! as String,
  p['studentId']! as String,
  commandId,
  (d) {
    final q = p['questionId']! as String;
    final marks = Marks.parse(p['marks']! as String);
    final feedback = p['feedback'] as String?;
    final answers = [
      for (final a in (d['answers'] as List? ?? const []))
        (a as Map).cast<String, dynamic>(),
    ];
    final i = answers.indexWhere((a) => a['questionId'] == q);
    final old = i < 0 ? null : answers[i]['awardedMarks'] as String?;
    if (old != null &&
        Marks.parse(old) == marks &&
        (i < 0 || answers[i]['feedback'] == feedback)) {
      return null;
    }
    final next = <String, dynamic>{
      ...(i < 0 ? {'questionId': q} : answers[i]),
      'awardedMarks': marks.toWire(),
      'feedback': feedback,
      'gradedAt': DateTime.now().toUtc().toIso8601String(),
    };
    if (i < 0) {
      answers.add(next);
    } else {
      answers[i] = next;
    }
    var graded = (d['essaysGraded'] as int?) ?? 0;
    final total = (d['essaysTotal'] as int?) ?? 0;
    if (old == null && graded < total) graded++;
    final essay =
        _h(d['essayScore']) - (old == null ? 0 : _h(old)) + marks.hundredths;
    return recomputeTotals({
      ...d,
      'answers': answers,
      'essaysGraded': graded,
      'essayScore': Marks(essay < 0 ? 0 : essay).toWire(),
    });
  },
);

Future<void> _applyBonus(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => _rewrite(
  tx,
  p['examId']! as String,
  p['studentId']! as String,
  commandId,
  (d) => recomputeTotals({
    ...d,
    'manualBonus': Marks.parse(p['bonus']! as String).toWire(),
  }),
);

Future<void> _applyApprove(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  for (final s in (p['studentIds']! as List).cast<String>()) {
    await _rewrite(tx, p['examId']! as String, s, commandId, (d) {
      // The server skips a result whose essays are not all graded.
      final total = (d['essaysTotal'] as int?) ?? 0;
      if ((d['essaysGraded'] as int?) != total) return null;
      if (d['essayState'] == 'approved') return null;
      final at = d['approvedAt'] ?? DateTime.now().toUtc().toIso8601String();
      // Without essays the server stamps the approval but `essayState` stays
      // `none` (exam-results.service.ts).
      if (total == 0) {
        return d['approvedAt'] != null ? null : {...d, 'approvedAt': at};
      }
      return {...d, 'essayState': 'approved', 'approvedAt': at};
    });
  }
}

/// A paper sheet. The server refuses it for a student whose stored result is
/// online (`result_is_online`): nothing is projected then. Answers are not
/// projected (the feed hides their correctness until the exam finishes, R13); a
/// typed `overrideScore` becomes the score.
Future<void> _applyPaper(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  final examId = p['examId']! as String;
  final studentId = p['studentId']! as String;
  final override = p['overrideScore'] as String?;
  Map<String, dynamic> change(Map<String, dynamic> d) {
    var next = {
      ...d,
      'source': 'paper',
      'attempt': 0,
      'status': 'submitted',
      'paperModel': p['model'],
    };
    if (override != null) {
      // A typed score replaces the whole marking: keep the parts consistent.
      next = recomputeTotals({
        ...next,
        'autoScore': Marks.parse(override).toWire(),
        'essayScore': '0.00',
      });
      // A new local row has no total yet (0), which would clamp the typed
      // score to 0; the repository already checked it against the student's
      // total, so show it as typed until the feed's row replaces this one.
      if (_h(next['totalMarks']) == 0) {
        final typed = Marks.parse(override).toWire();
        next = {...next, 'score': typed, 'effectiveScore': typed};
      }
    }
    return next;
  }

  final spec = feedTableFor('exam_results')!;
  final id = examResultId(examId, studentId);
  final rows = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (rows.isEmpty) {
    final total = await _typedTotal(tx, examId);
    // Natural key (exam, student) is free: a pending row until the feed's arrives.
    final now = DateTime.now().toUtc().toIso8601String();
    await tx.insert(
      spec.table,
      spec.toRow(
        id,
        change({
          'id': id,
          'examId': examId,
          'studentId': studentId,
          'source': 'paper',
          'attempt': 0,
          'revision': null,
          'status': 'submitted',
          'answers': <Object>[],
          'unknownAnswerIds': <String>[],
          'startedAt': null,
          'submittedAt': null,
          'timeTakenSeconds': null,
          'blockedReason': null,
          'tabSwitches': <Object>[],
          'tabSwitchCount': 0,
          'paperModel': null,
          'offRoster': false,
          'totalMarks': total ?? '0.00',
          'autoScore': '0.00',
          'essayScore': '0.00',
          'score': '0.00',
          'bonusEarned': '0.00',
          'manualBonus': '0.00',
          'bonus': '0.00',
          'effectiveScore': '0.00',
          'percentage': '0.00',
          'rank': null,
          'essayState': 'none',
          'essaysTotal': 0,
          'essaysGraded': 0,
          'approvedBy': null,
          'approvedAt': null,
          'familyVisible': false,
          'familyVisibleAt': null,
          'updatedAt': now,
        }),
        pending: true,
        pendingCommandId: commandId,
      ),
    );
    return;
  }
  await _rewrite(tx, examId, studentId, commandId, (d) {
    if (d['source'] == 'online') return null;
    return change(d);
  });
}

/// What a paper exam without questions is marked out of; null for an exam with questions, whose total only the server knows.
Future<String?> _typedTotal(Transaction tx, String examId) async {
  final spec = feedTableFor('exams')!;
  final rows = await tx.query(spec.table, where: 'id = ?', whereArgs: [examId]);
  if (rows.isEmpty) return null;
  final d = spec.decodeData(rows.first);
  return d['questionCount'] == 0 ? d['paperTotal'] as String? : null;
}

/// Rewrites the stored result of (exam, student) through [change] (null = leave
/// it), keeping the index columns in step. An authoritative row's marker stays 0
/// (acked clearing must never drop a server row); a pending row follows
/// [commandId]. A missing row is left missing.
Future<void> _rewrite(
  Transaction tx,
  String examId,
  String studentId,
  String commandId,
  Map<String, dynamic>? Function(Map<String, dynamic> data) change,
) async {
  final spec = feedTableFor('exam_results')!;
  final id = examResultId(examId, studentId);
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
