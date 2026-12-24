import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Version of the portable per-student question set algorithm.
///
/// Must equal `algorithmVersion` in `apps/api/src/exams/question-set.vectors.json`.
const questionSetAlgorithmVersion = 1;

/// A smart student's hard-question quota. A `hardCount` of null or 0 means
/// `floor(n / 5)` (ruling R3).
class SmartStudent {
  const SmartStudent({required this.studentId, this.hardCount});

  factory SmartStudent.fromJson(Map<String, dynamic> json) => SmartStudent(
    studentId: json['studentId'] as String,
    hardCount: json['hardCount'] as int?,
  );

  final String studentId;
  final int? hardCount;
}

/// The exam settings that drive [studentQuestionSet]; mirrors the `exams`
/// feed settings keys plus the exam id (preflight P3-16).
class ExamSettings {
  const ExamSettings({
    required this.examId,
    required this.shuffleQuestions,
    required this.shuffleOptions,
    this.questionsPerStudent,
    this.essaysPerStudent,
    this.smartStudents = const [],
    this.bonusStudentIds = const [],
  });

  factory ExamSettings.fromJson(Map<String, dynamic> json) => ExamSettings(
    examId: json['examId'] as String,
    shuffleQuestions: json['shuffleQuestions'] as bool,
    shuffleOptions: json['shuffleOptions'] as bool,
    questionsPerStudent: json['questionsPerStudent'] as int?,
    essaysPerStudent: json['essaysPerStudent'] as int?,
    smartStudents: [
      for (final s in (json['smartStudents'] as List? ?? const []))
        SmartStudent.fromJson(s as Map<String, dynamic>),
    ],
    bonusStudentIds: [
      for (final id in (json['bonusStudentIds'] as List? ?? const []))
        id as String,
    ],
  );

  final String examId;
  final bool shuffleQuestions;
  final bool shuffleOptions;
  final int? questionsPerStudent;
  final int? essaysPerStudent;
  final List<SmartStudent> smartStudents;
  final List<String> bonusStudentIds;
}

/// The subset of a frozen exam question that the set selection needs.
class FrozenQuestion {
  const FrozenQuestion({
    required this.id,
    required this.position,
    required this.type,
    required this.isBonus,
    required this.difficulty,
    required this.optionsInImage,
    required this.optionCount,
  });

  factory FrozenQuestion.fromJson(Map<String, dynamic> json) => FrozenQuestion(
    id: json['id'] as String,
    position: json['position'] as int,
    type: json['type'] as String,
    isBonus: json['isBonus'] as bool,
    difficulty: json['difficulty'] as String,
    optionsInImage: json['optionsInImage'] as bool,
    optionCount: json['optionCount'] as int,
  );

  final String id;
  final int position;

  /// `mcq`, `numeric` or `essay`.
  final String type;
  final bool isBonus;

  /// `easy`, `medium` or `hard`.
  final String difficulty;
  final bool optionsInImage;
  final int optionCount;

  FrozenQuestion _lower() => FrozenQuestion(
    id: id.toLowerCase(),
    position: position,
    type: type,
    isBonus: isBonus,
    difficulty: difficulty,
    optionsInImage: optionsInImage,
    optionCount: optionCount,
  );
}

/// One student's question set. All ids are lowercase.
class QuestionSet {
  const QuestionSet({
    required this.questionIds,
    required this.bonusIds,
    required this.optionOrder,
    required this.modelNumber,
  });

  /// Auto-graded questions, then essays.
  final List<String> questionIds;

  /// Bonus questions visible to this student, by position.
  final List<String> bonusIds;

  /// Displayed order of option indexes, only for shown, shuffled MCQs.
  final Map<String, List<int>> optionOrder;

  /// 100..999, printed on paper; depends on exam and student only.
  final int modelNumber;
}

String _h(List<String> parts) =>
    sha256.convert(utf8.encode(parts.join('|'))).toString();

/// Stable sort (Dart's [List.sort] is not guaranteed stable; JS's is).
List<T> _stableSorted<T>(Iterable<T> xs, int Function(T a, T b) cmp) {
  final indexed = xs.toList().asMap().entries.toList();
  indexed.sort((a, b) {
    final c = cmp(a.value, b.value);
    return c != 0 ? c : a.key.compareTo(b.key);
  });
  return [for (final e in indexed) e.value];
}

List<FrozenQuestion> _byPos(Iterable<FrozenQuestion> xs) =>
    _stableSorted(xs, (a, b) {
      final c = a.position.compareTo(b.position);
      return c != 0 ? c : a.id.compareTo(b.id);
    });

List<FrozenQuestion> _byKey(
  String purpose,
  String examId,
  String seedKey,
  Iterable<FrozenQuestion> xs,
) {
  final keyed = [
    for (final q in xs) (q: q, k: _h([purpose, examId, seedKey, q.id])),
  ];
  return [
    for (final x in _stableSorted(keyed, (a, b) => a.k.compareTo(b.k))) x.q,
  ];
}

/// The id of a student who does not exist: the order of printed model [model]
/// (from 1, `أ`) of a photocopied exam is their question set. As
/// `paperModelSeed` in `apps/api/src/exams/question-set.ts`.
String paperModelSeed(String examId, int model) {
  final h = _h(['paper-model', examId.toLowerCase(), '$model']);
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20, 32)}';
}

/// Whether every student gets the same questions, in whatever order: only then
/// can an exam be printed in a few models.
bool sameQuestionsForAll(ExamSettings s, List<FrozenQuestion> questions) {
  final bonus = questions.where((q) => q.isBonus).length;
  final essays = questions.where((q) => !q.isBonus && q.type == 'essay').length;
  final auto = questions.length - bonus - essays;
  final n = s.questionsPerStudent, m = s.essaysPerStudent;
  return (n == null || n < 1 || n >= auto) &&
      (m == null || m < 0 || m >= essays) &&
      (bonus == 0 || s.bonusStudentIds.isEmpty);
}

/// The deterministic per-student question set: a byte-for-byte port of
/// `studentQuestionSet` in `apps/api/src/exams/question-set.ts`
/// (docs/SYNC_PROTOCOL.md "Per-student question set"). It must reproduce every
/// case in `question-set.vectors.json`.
///
/// String comparisons use [String.compareTo], which compares UTF-16 code
/// units, matching JavaScript's `<`.
QuestionSet studentQuestionSet({
  required ExamSettings settings,
  required List<FrozenQuestion> questions,
  required String studentId,
  required int attempt,
}) {
  // R3: lowercase every uuid input first.
  final examId = settings.examId.toLowerCase();
  final smartStudents = [
    for (final s in settings.smartStudents)
      SmartStudent(
        studentId: s.studentId.toLowerCase(),
        hardCount: s.hardCount,
      ),
  ];
  final bonusStudentIds = [
    for (final id in settings.bonusStudentIds) id.toLowerCase(),
  ];
  final qs = [for (final q in questions) q._lower()];
  final sid = studentId.toLowerCase();
  final seedKey = attempt == 0 ? sid : '$sid#$attempt';

  final auto = _byPos(qs.where((q) => !q.isBonus && q.type != 'essay'));
  final essays = _byPos(qs.where((q) => !q.isBonus && q.type == 'essay'));
  final bonus = _byPos(qs.where((q) => q.isBonus));

  final qps = settings.questionsPerStudent;
  final n = qps != null && qps >= 1 && qps < auto.length ? qps : auto.length;
  final pool = _byKey('subset', examId, seedKey, auto);
  final List<FrozenQuestion> selected;
  if (n == auto.length) {
    selected = pool;
  } else {
    final hard = pool.where((q) => q.difficulty == 'hard').toList();
    final rest = pool.where((q) => q.difficulty != 'hard').toList();
    SmartStudent? smart;
    for (final s in smartStudents) {
      if (s.studentId == sid) {
        smart = s;
        break;
      }
    }
    var want = 0;
    if (smart != null) {
      final hc = smart.hardCount;
      want = hc != null && hc > 0 ? hc : n ~/ 5;
    }
    if (want > n) want = n;
    final take = hard.length < want ? hard.length : want;
    selected = [...hard.take(take), ...rest.take(n - take)];
    if (selected.length < n) {
      selected.addAll(hard.skip(take).take(n - selected.length));
    }
  }
  final ordered = settings.shuffleQuestions
      ? _byKey('order', examId, seedKey, selected)
      : _byPos(selected);

  final eps = settings.essaysPerStudent;
  final m = eps != null && eps >= 0 && eps < essays.length
      ? eps
      : essays.length;
  final picked = m < essays.length || settings.shuffleQuestions
      ? _byKey('essays', examId, seedKey, essays).take(m).toList()
      : essays.take(m).toList();

  final bonusIds = bonusStudentIds.isEmpty || bonusStudentIds.contains(sid)
      ? [for (final q in bonus) q.id]
      : <String>[];

  final shown = [
    ...ordered,
    ...picked,
    ...bonus.where((q) => bonusIds.contains(q.id)),
  ];
  final optionOrder = <String, List<int>>{};
  if (settings.shuffleOptions) {
    for (final q in shown) {
      if (q.type != 'mcq' || q.optionsInImage) continue;
      final keyed = [
        for (var i = 0; i < q.optionCount; i++)
          (i: i, k: _h(['options', examId, seedKey, q.id, '$i'])),
      ];
      optionOrder[q.id] = [
        for (final x in _stableSorted(keyed, (a, b) => a.k.compareTo(b.k))) x.i,
      ];
    }
  }

  final modelNumber =
      100 +
      int.parse(_h(['model', examId, sid]).substring(0, 8), radix: 16) % 900;

  return QuestionSet(
    questionIds: [
      for (final q in [...ordered, ...picked]) q.id,
    ],
    bonusIds: bonusIds,
    optionOrder: optionOrder,
    modelNumber: modelNumber,
  );
}
