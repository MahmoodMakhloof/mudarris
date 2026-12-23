import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/exam_files_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/students_repository.dart';
import 'exam_routes.dart';
import 'paper_sheet.dart';
import 'result_labels.dart';

/// Shown on the paper screens while the exam is a draft (R15): the server accepts
/// a sheet then and later ignores it.
const kPaperDraftWarningAr =
    'الامتحان لسه مسودة. الورقة اللي تسجّلها دلوقتي بتتجاهل بعد ما الامتحان يتجهّز، '
    'فجهّز الامتحان الأول وبعدين سجّل الأوراق.';

/// The printed letters of the options.
const kOptionLetters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و'];

/// Paper entry: the roster of the exam with who already has a sheet. Needs
/// `grade_exams` (fail closed).
class PaperEntryPage extends StatelessWidget {
  const PaperEntryPage({
    super.key,
    required this.exams,
    required this.results,
    required this.students,
    required this.examId,
  });

  final ExamsAccess exams;
  final ExamResultsAccess results;
  final StudentsAccess students;
  final String examId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إدخال الأوراق')),
      body: PermissionGate(
        perm: kGradeExams,
        child: StreamBuilder<ExamEntry?>(
          stream: exams.watchOne(examId),
          builder: (context, examSnap) {
            final exam = examSnap.data?.exam;
            if (exam == null) {
              return examSnap.connectionState == ConnectionState.waiting
                  ? const Center(child: CircularProgressIndicator())
                  : const Center(
                      child: MdEmptyState(title: 'الامتحان غير موجود'),
                    );
            }
            return StreamBuilder<List<StudentEntry>>(
              stream: students.watch(groupId: exam.groupId),
              builder: (context, stuSnap) => StreamBuilder<List<ResultEntry>>(
                stream: results.watchForExam(examId),
                builder: (context, resSnap) {
                  if (stuSnap.data == null || resSnap.data == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return _body(context, exam, stuSnap.data!, resSnap.data!);
                },
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    ExamRow exam,
    List<StudentEntry> roster,
    List<ResultEntry> existing,
  ) {
    final c = MdColors.of(context);
    final bySt = {for (final e in existing) e.row.studentId: e};
    final only = exam.participantStudentIds.toSet();
    final list = [
      for (final s in roster)
        if (only.isEmpty || only.contains(s.student.id)) s,
    ]..sort((a, b) => a.student.name.compareTo(b.student.name));
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        Text(exam.title, style: MdType.titleL.copyWith(color: c.text)),
        if (exam.status == ExamStatus.draft) ...[
          const SizedBox(height: MdSpace.s3),
          MdCard(
            key: const Key('draftWarning'),
            child: Text(
              kPaperDraftWarningAr,
              style: MdType.body.copyWith(color: c.text),
            ),
          ),
        ],
        const SizedBox(height: MdSpace.s3),
        if (list.isEmpty)
          const MdEmptyState(title: 'لا يوجد طلاب في المجموعة')
        else
          for (final s in list)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: _row(context, s, bySt[s.student.id]),
            ),
      ],
    );
  }

  Widget _row(BuildContext context, StudentEntry s, ResultEntry? r) {
    final online = r?.row.source == ResultSource.online;
    final paper = r?.row.source == ResultSource.paper;
    return MdListRow(
      key: Key('paperStudent:${s.student.id}'),
      title: s.student.name,
      subtitle: paper ? 'الدرجة ${scoreLine(r!.row)}' : null,
      onTap: online
          ? null
          : () => context.push<void>(examPaperSheetRoute(examId, s.student.id)),
      trailing: online
          ? const MdPill(label: 'حلّ أونلاين')
          : paper
          ? const MdPill(label: 'اتسجّلت', tone: MdPillTone.ok)
          : const MdPill(label: 'لسه'),
    );
  }
}

/// One student's paper sheet: the model number, the printed options and the
/// teacher's marking (or a typed total). Needs `grade_exams`.
class PaperSheetPage extends StatefulWidget {
  const PaperSheetPage({
    super.key,
    required this.exams,
    required this.results,
    required this.files,
    required this.examId,
    required this.studentId,
    this.students,
  });

  final ExamsAccess exams;
  final ExamResultsAccess results;
  final ExamFilesAccess files;
  final String examId;
  final String studentId;
  final StudentsAccess? students;

  @override
  State<PaperSheetPage> createState() => _PaperSheetPageState();
}

class _SheetData {
  const _SheetData(this.exam, this.sheet, this.copy, this.result);

  final ExamRow exam;
  final PaperSheet sheet;
  final PaperCopy? copy;
  final ExamResultRow? result;
}

class _PaperSheetPageState extends State<PaperSheetPage> {
  Future<_SheetData>? _dataFuture;
  Future<_SheetData> get _data => _dataFuture ??= _load();
  set _data(Future<_SheetData> v) => _dataFuture = v;
  final _override = NormalizingController.money();

  /// Printed position per question id (MCQ) and marked-correct per numeric id.
  final _picked = <String, int>{};
  final _numeric = <String, bool>{};
  bool _seeded = false;
  bool _busy = false;

  @override
  void dispose() {
    _override.dispose();
    super.dispose();
  }

  Future<_SheetData> _load() async {
    final exam = (await widget.exams.watchOne(widget.examId).first)?.exam;
    if (exam == null) throw StateError('exam');
    ExamQuestionFile file;
    try {
      file = await widget.files.readLocal(widget.examId, ExamFileSet.questions);
    } on ExamFileMissing {
      file = await widget.files.questions(widget.examId);
    }
    final sheet = PaperSheet.build(
      exam: exam,
      file: file,
      studentId: widget.studentId,
    );
    final copy = await widget.results.paperCopy(
      widget.examId,
      widget.studentId,
    );
    final result =
        (await widget.results.watchOne(widget.examId, widget.studentId).first)
            ?.row;
    return _SheetData(exam, sheet, copy, result);
  }

  void _seed(_SheetData d) {
    if (_seeded) return;
    _seeded = true;
    final copy = d.copy;
    if (copy == null) return;
    for (final a in copy.answers) {
      final pq = d.sheet.questions.where((q) => q.question.id == a.questionId);
      if (pq.isEmpty) continue;
      final q = pq.first;
      if (a.selectedOption != null) {
        final printed = q.printedOf(a.selectedOption!);
        if (printed != null) _picked[a.questionId] = printed;
      }
      if (a.numericMarkedCorrect != null) {
        _numeric[a.questionId] = a.numericMarkedCorrect!;
      }
    }
    if (copy.overrideScore != null) _override.text = copy.overrideScore!;
  }

  Future<void> _save(_SheetData d) async {
    setState(() => _busy = true);
    final answers = <PaperAnswer>[];
    for (final q in d.sheet.questions) {
      final id = q.question.id;
      switch (q.question.type) {
        case QuestionType.mcq:
          final p = _picked[id];
          if (p != null) {
            answers.add(PaperAnswer(id, selectedOption: q.originalOf(p)));
          }
        case QuestionType.numeric:
          final n = _numeric[id];
          if (n != null) answers.add(PaperAnswer(id, numericMarkedCorrect: n));
        default:
          break;
      }
    }
    try {
      await widget.results.recordPaper(
        examId: widget.examId,
        studentId: widget.studentId,
        answers: answers,
        overrideScoreText: _override.text,
        totalMarks: d.sheet.total,
        setHasEssays: d.sheet.hasEssays,
      );
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('اتسجّلت الورقة.')));
      if (context.canPop()) context.pop();
    } on ExamResultInputError catch (e) {
      _snack(e.messageAr);
    } on Object {
      _snack(kGenericErrorAr);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ورقة الطالب')),
      body: PermissionGate(
        perm: kGradeExams,
        // A Builder: the file is requested only once the gate lets the page in.
        child: Builder(
          builder: (context) => FutureBuilder<_SheetData>(
            future: _data,
            builder: (context, snap) {
              if (snap.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MdEmptyState(
                        title: 'تعذّر تحميل الأسئلة',
                        body: examFilesErrorAr(snap.error!),
                      ),
                      MdButton(
                        key: const Key('retrySheet'),
                        label: 'إعادة',
                        kind: MdButtonKind.ghost,
                        onPressed: () => setState(() {
                          _data = _load();
                        }),
                      ),
                    ],
                  ),
                );
              }
              final d = snap.data;
              if (d == null) {
                return const Center(child: CircularProgressIndicator());
              }
              _seed(d);
              return _body(context, d);
            },
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, _SheetData d) {
    final c = MdColors.of(context);
    final online = d.result?.source == ResultSource.online;
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        StreamBuilder<StudentEntry?>(
          stream: widget.students?.watchOne(widget.studentId),
          builder: (context, s) => Text(
            s.data?.student.name ?? kUnknownStudentAr,
            style: MdType.titleL.copyWith(color: c.text),
          ),
        ),
        const SizedBox(height: MdSpace.s1),
        Text(
          'رقم النموذج: ${d.sheet.modelNumber}',
          key: const Key('modelNumber'),
          style: MdType.titleM.copyWith(color: c.accent),
        ),
        Text(
          'الدرجة الكلية: ${d.sheet.total.toWire()}',
          style: MdType.body.copyWith(color: c.textMuted),
        ),
        if (d.exam.status == ExamStatus.draft) ...[
          const SizedBox(height: MdSpace.s3),
          MdCard(
            key: const Key('draftWarning'),
            child: Text(
              kPaperDraftWarningAr,
              style: MdType.body.copyWith(color: c.text),
            ),
          ),
        ],
        if (online) ...[
          const SizedBox(height: MdSpace.s3),
          MdCard(
            key: const Key('onlineLocked'),
            child: Text(
              errorMessageAr('result_is_online'),
              style: MdType.body.copyWith(color: c.text),
            ),
          ),
        ],
        const SizedBox(height: MdSpace.s4),
        for (final q in d.sheet.questions)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
            child: _QuestionBox(
              pq: q,
              picked: _picked[q.question.id],
              numeric: _numeric[q.question.id],
              enabled: !online,
              onPick: (p) => setState(() {
                if (_picked[q.question.id] == p) {
                  _picked.remove(q.question.id);
                } else {
                  _picked[q.question.id] = p;
                }
              }),
              onNumeric: (v) => setState(() {
                if (_numeric[q.question.id] == v) {
                  _numeric.remove(q.question.id);
                } else {
                  _numeric[q.question.id] = v;
                }
              }),
            ),
          ),
        const SizedBox(height: MdSpace.s2),
        if (d.sheet.hasEssays)
          Text(
            'فيه أسئلة مقالية: بتتصحح من شاشة تصحيح المقالي، ومش ينفع تكتب الدرجة الكلية.',
            key: const Key('essaysNote'),
            style: MdType.bodyS.copyWith(color: c.textMuted),
          )
        else
          MdTextField(
            key: const Key('overrideScore'),
            label: 'الدرجة الكلية (اختياري، بدل التصحيح سؤال بسؤال)',
            controller: _override,
            keyboardType: _override.keyboardType,
            textDirection: TextDirection.ltr,
            enabled: !online,
          ),
        const SizedBox(height: MdSpace.s4),
        MdButton(
          key: const Key('savePaper'),
          label: 'حفظ الورقة',
          expand: true,
          onPressed: _busy || online ? null : () => _save(d),
        ),
      ],
    );
  }
}

class _QuestionBox extends StatelessWidget {
  const _QuestionBox({
    required this.pq,
    required this.picked,
    required this.numeric,
    required this.enabled,
    required this.onPick,
    required this.onNumeric,
  });

  final PaperQuestion pq;
  final int? picked;
  final bool? numeric;
  final bool enabled;
  final ValueChanged<int> onPick;
  final ValueChanged<bool> onNumeric;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final q = pq.question;
    return MdCard(
      key: Key('paperQ:${q.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'سؤال ${pq.number} · ${q.marks.toWire()}',
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              if (pq.bonus) const MdPill(label: 'إضافي', tone: MdPillTone.caution),
              if (q.cancelled)
                const MdPill(label: 'ملغي', tone: MdPillTone.warn),
            ],
          ),
          if (q.text != null) ...[
            const SizedBox(height: MdSpace.s1),
            Text(q.text!, style: MdType.bodyS.copyWith(color: c.textMuted)),
          ],
          const SizedBox(height: MdSpace.s2),
          if (q.type == QuestionType.mcq)
            Wrap(
              spacing: MdSpace.s2,
              children: [
                for (var p = 0; p < pq.optionCount && p < 6; p++)
                  ChoiceChip(
                    key: Key('opt:${q.id}:$p'),
                    label: Text(kOptionLetters[p]),
                    selected: picked == p,
                    onSelected: enabled ? (_) => onPick(p) : null,
                  ),
              ],
            )
          else if (q.type == QuestionType.numeric)
            Wrap(
              spacing: MdSpace.s2,
              children: [
                ChoiceChip(
                  key: Key('num:${q.id}:true'),
                  label: const Text('صحيحة'),
                  selected: numeric == true,
                  onSelected: enabled ? (_) => onNumeric(true) : null,
                ),
                ChoiceChip(
                  key: Key('num:${q.id}:false'),
                  label: const Text('خاطئة'),
                  selected: numeric == false,
                  onSelected: enabled ? (_) => onNumeric(false) : null,
                ),
              ],
            )
          else
            Text(
              'سؤال مقالي: بيتصحح من شاشة المقالي.',
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
        ],
      ),
    );
  }
}
