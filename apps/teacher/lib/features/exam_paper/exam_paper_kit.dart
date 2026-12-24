import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/day_label.dart';
import '../../core/egypt_defaults.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/exam_results_repository.dart';
import '../exams/paper_sheet.dart';
import '../exams/result_labels.dart' show markText;
import 'answer_sheet_pdf.dart';
import 'question_paper_pdf.dart';
import 'sheet_layout.dart';

/// How the class gets the paper.
enum PaperPlan {
  /// One paper, photocopied for everybody.
  same,

  /// A few models (أ, ب, ج, د) in different orders, each photocopied.
  models,

  /// A paper with each student's name.
  each,
}

/// The questions with circles of one paper, and where the circles are.
class SheetRows {
  const SheetRows(this.sheet, this.rows, this.layout);

  final PaperSheet sheet;

  /// The questions behind the rows, in order.
  final List<PaperQuestion> rows;
  final SheetLayout layout;

  List<int> get options => [for (final q in rows) q.optionCount];
}

/// What the circles of a sheet came to.
class SheetMark {
  const SheetMark({
    required this.answers,
    required this.right,
    required this.earned,
    required this.of,
  });

  /// In the exam's own option order, ready to be recorded.
  final List<PaperAnswer> answers;

  /// How many rows are right.
  final int right;
  final Marks earned;

  /// What the rows are worth together (bonus questions left out).
  final Marks of;
}

/// One exam on paper: what is printed for the class, and what a photographed sheet means. Everything here comes from the
/// exam's frozen questions, so it works without internet.
class ExamPaperKit {
  ExamPaperKit({
    required this.exam,
    required this.file,
    required this.roster,
    required this.copy,
    this.group,
  });

  final ExamRow exam;
  final ExamQuestionFile file;

  /// Who sits it, by name.
  final List<StudentRow> roster;
  final GroupRow? group;
  final TeacherCopy copy;

  /// 1 when everybody has the same paper, more when it can be printed in models, 0 when each student has their own
  /// questions.
  late final int models = paperModelsOf(exam, file);

  List<PaperPlan> get plans => switch (models) {
    0 => const [PaperPlan.each],
    1 => const [PaperPlan.same, PaperPlan.each],
    _ => const [PaperPlan.models, PaperPlan.each],
  };

  /// Most of the questions are read from the left: the paper is an English one.
  late final bool ltr = paperReadsLeft(file);

  /// Whether the camera can mark anything: some questions have options.
  bool get hasCircles => file.questions.any(_circled);

  /// Whether some questions are left for the teacher's own eye.
  bool get byHand => file.questions.any((q) => !_circled(q) && !q.cancelled);

  static bool _circled(ExamFileQuestion q) =>
      q.type == QuestionType.mcq && (q.optionCount ?? 0) >= 2;

  /// The questions and the settings that decide their order.
  late final String mark = sha256
      .convert(
        utf8.encode(
          [
            file.hash,
            exam.shuffleQuestions,
            exam.shuffleOptions,
            exam.questionsPerStudent,
            exam.essaysPerStudent,
            for (final s in exam.smartStudents) '${s.studentId}/${s.hardCount}',
            ...exam.bonusStudentIds,
          ].join('|'),
        ),
      )
      .toString()
      .substring(0, 6);

  final _sheets = <String, PaperSheet>{};

  /// The paper of a student, or of model [model] whoever has it.
  PaperSheet sheetOf({String? studentId, int? model}) => _sheets.putIfAbsent(
    model == null ? '$studentId' : 'model $model',
    () => PaperSheet.build(
      exam: exam,
      file: file,
      // Without models and without a name everybody has this one.
      studentId: studentId ?? exam.id,
      model: model,
    ),
  );

  /// The circles of one paper on [size]; null when they do not fit on it.
  SheetRows? rowsOf(PaperSheet sheet, SheetSize size) {
    final rows = [
      for (final q in sheet.questions)
        if (_circled(q.question)) q,
    ];
    if (rows.isEmpty) return null;
    final options = rows
        .fold(2, (m, q) => q.optionCount > m ? q.optionCount : m)
        .clamp(2, 6);
    if (rows.length > SheetLayout.capacity(size, options)) return null;
    return SheetRows(
      sheet,
      rows,
      SheetLayout(
        size: size,
        questions: rows.length,
        options: options,
        ltr: ltr,
      ),
    );
  }

  List<PaperSheet> _every(PaperPlan plan, int models) => switch (plan) {
    PaperPlan.same => [sheetOf()],
    PaperPlan.models => [for (var m = 1; m <= models; m++) sheetOf(model: m)],
    PaperPlan.each => [for (final s in roster) sheetOf(studentId: s.id)],
  };

  /// The smallest paper every sheet of [plan] fits on; null when there are too many questions, or none with circles.
  SheetSize? sizeOf(PaperPlan plan, {int models = 1}) {
    final all = _every(plan, models);
    if (all.isEmpty) return null;
    for (final size in [SheetSize.half, SheetSize.full]) {
      if (all.every((s) => rowsOf(s, size) != null)) return size;
    }
    return null;
  }

  /// Model of the [i]th student of the class: they are dealt out in turn, so two who sit together rarely share one.
  int _dealt(int i, int models) => i % models + 1;

  // ---- what is printed ------------------------------------------------------

  AnswerSheet _sheet(
    PaperSheet paper,
    SheetSize size, {
    StudentRow? student,
    int? model,
    bool key = false,
  }) {
    final r = rowsOf(paper, size)!;
    final hand = [
      for (final q in paper.questions)
        if (!_circled(q.question)) q,
    ];
    return AnswerSheet(
      layout: r.layout,
      rows: [
        for (final q in r.rows) (number: q.number, options: q.optionCount),
      ],
      byHand: [for (final q in hand) q.number],
      modelLetter: model == null ? null : modelLetter(model, latin: ltr),
      code: key
          ? null
          : SheetCode(
              examId: exam.id,
              studentId: student?.id,
              model: model,
              size: size,
              ltr: ltr,
              mark: mark,
            ),
      studentName: key ? (ltr ? 'Answer key' : 'نموذج الإجابة') : student?.name,
      groupName: student == null ? null : group?.name,
      filled: !key
          ? null
          : [
              for (final q in r.rows)
                {
                  for (final o in q.question.correctOptions ?? const <int>[])
                    ?q.printedOf(o),
                },
            ],
      note: !key || hand.isEmpty
          ? null
          : [
              for (final q in hand)
                '${q.number}: ${q.question.type == QuestionType.essay ? (ltr ? 'essay' : 'مقالي') : (q.question.acceptedAnswers ?? const ['—']).first}',
            ].join('   |   '),
    );
  }

  /// The answer sheets: one with each student's name, or one for each paper to photocopy. A sheet without a name is only
  /// for papers that are the same for many, or nobody could tell whose order it is.
  List<AnswerSheet> answerSheets(
    PaperPlan plan,
    SheetSize size, {
    required bool named,
    int models = 1,
  }) {
    if (!named && plan != PaperPlan.each) {
      return [
        for (final (i, p) in _every(plan, models).indexed)
          // Two on a page, or half of the paper goes out empty.
          for (var twice = 0; twice < (size == SheetSize.half ? 2 : 1); twice++)
            _sheet(p, size, model: plan == PaperPlan.models ? i + 1 : null),
      ];
    }
    return [
      for (final (i, s) in roster.indexed)
        switch (plan) {
          PaperPlan.models => () {
            final m = _dealt(i, models);
            return _sheet(
              sheetOf(model: m),
              size,
              student: s,
              model: m,
            );
          }(),
          PaperPlan.same => _sheet(sheetOf(), size, student: s),
          PaperPlan.each => _sheet(sheetOf(studentId: s.id), size, student: s),
        },
    ];
  }

  /// The sheets with the right circles filled, for marking by eye: one for each paper that many students have.
  List<AnswerSheet> keys(PaperPlan plan, SheetSize size, {int models = 1}) => [
    for (final (i, p) in _every(plan, models).indexed)
      _sheet(
        p,
        size,
        model: plan == PaperPlan.models ? i + 1 : null,
        key: true,
      ),
  ];

  List<QuestionPaper> papers(PaperPlan plan, {int models = 1}) =>
      switch (plan) {
        PaperPlan.same => [QuestionPaper(sheetOf().questions)],
        PaperPlan.models => [
          for (var m = 1; m <= models; m++)
            QuestionPaper(
              sheetOf(model: m).questions,
              modelLetter: modelLetter(m, latin: ltr),
            ),
        ],
        PaperPlan.each => [
          for (final s in roster)
            QuestionPaper(
              sheetOf(studentId: s.id).questions,
              studentName: s.name,
              groupName: group?.name,
            ),
        ],
      };

  /// What a paper of [plan] is marked out of. When students have different questions the first one stands for all: their
  /// numbers are the same, and the marks nearly always.
  Marks papersTotal(PaperPlan plan) =>
      plan == PaperPlan.each && roster.isNotEmpty
      ? sheetOf(studentId: roster.first.id).total
      : sheetOf(model: plan == PaperPlan.models ? 1 : null).total;

  static const _monthsEn = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December', //
  ];

  String get _day {
    final d = DateTime.tryParse('${exam.examDate}T00:00:00Z');
    if (d == null) return exam.examDate;
    return ltr
        ? '${d.day} ${_monthsEn[d.month - 1]} ${d.year}'
        : '${dayLabelAr(exam.examDate)} ${d.year}';
  }

  /// Subject and year.
  String get _subject => [
    exam.subject,
    if (group != null && !ltr) EgyptDefaults.gradeSpoken(group!.gradeYear),
  ].where((s) => s.isNotEmpty).join('، ');

  QuestionPaperHead paperHead(Marks total) => QuestionPaperHead(
    title: exam.title,
    teacher: copy.titleWithName,
    subject: _subject,
    day: _day,
    time: ltr
        ? 'Time: ${exam.durationMinutes} minutes'
        : 'الزمن: ${exam.durationMinutes} دقيقة',
    total: ltr ? 'Marks: ${markText(total)}' : 'الدرجة: ${markText(total)}',
    ltr: ltr,
  );

  AnswerSheetHead get sheetHead => AnswerSheetHead(
    title: exam.title,
    teacher: copy.titleWithName,
    detail: [
      exam.subject,
      _day,
    ].where((s) => s.isNotEmpty).join(ltr ? ', ' : '، '),
    ltr: ltr,
  );

  /// The ids of the pictures in the questions.
  Set<String> get imageIds => {for (final q in file.questions) ?q.imageId};

  // ---- what a sheet says ----------------------------------------------------

  /// The rows a photographed sheet has; null when it does not belong to this exam as it is now.
  SheetRows? rowsFor(SheetCode code) {
    if (code.examId != exam.id || code.mark != mark) return null;
    if (code.studentId == null && code.model == null && models != 1) {
      return null;
    }
    return rowsOf(
      sheetOf(studentId: code.studentId, model: code.model),
      code.size,
    );
  }

  /// The answers and the mark of [picked] (a printed option for each row, null for a blank one).
  SheetMark markOf(SheetRows r, List<int?> picked) {
    final answers = <PaperAnswer>[];
    var right = 0, earned = 0, of = 0;
    for (final (i, q) in r.rows.indexed) {
      final marks = q.question.marks.hundredths;
      if (!q.bonus) of += marks;
      final p = picked[i];
      final original = p == null ? null : q.originalOf(p);
      if (original != null) {
        answers.add(PaperAnswer(q.question.id, selectedOption: original));
      }
      final good =
          q.question.cancelled ||
          (original != null &&
              (q.question.correctOptions ?? const []).contains(original));
      if (good) {
        right++;
        earned += marks;
      }
    }
    return SheetMark(
      answers: answers,
      right: right,
      earned: Marks(earned > of ? of : earned),
      of: Marks(of),
    );
  }
}
