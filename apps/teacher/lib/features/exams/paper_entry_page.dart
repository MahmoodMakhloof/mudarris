import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../data/repos/exam_files_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/students_repository.dart';
import '../whatsapp/whatsapp_routes.dart';
import 'exam_routes.dart';
import 'paper_sheet.dart';
import 'result_labels.dart';

/// Shown on the paper screens while the exam is a draft (R15): the server accepts
/// a sheet then and later ignores it.
const kPaperDraftWarningAr =
    'الامتحان لسه مسودة. الورقة اللي تسجّلها دلوقتي بتتجاهل بعد ما الامتحان يتجهّز، '
    'فجهّز الامتحان الأول وبعدين سجّل الأوراق.';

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
      appBar: const MdAppBar(title: 'رصد الدرجات', section: MdSection.exam),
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
                      child: MdEmptyState(title: 'الامتحان مش موجود'),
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
    final done = list.where((s) => bySt[s.student.id] != null).length;
    final page = ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.exam,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                exam.title,
                style: MdType.displayL.copyWith(color: MdSection.exam.on),
              ),
              if (exam.marksOnly)
                Text(
                  'الدرجة من ${markText(exam.paperTotal!)}. اكتبها ودوس «التالي».',
                  style: MdType.body.copyWith(color: MdSection.exam.on),
                ),
              if (list.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s2),
                Text(
                  'اتسجّل $done من ${list.length}',
                  key: const Key('paperProgress'),
                  style: MdType.titleM.copyWith(color: MdSection.exam.on),
                ),
                const SizedBox(height: MdSpace.s2),
                MdProgressBar(
                  value: done / list.length,
                  height: 14,
                  color: MdSection.exam.on,
                  track: MdSection.exam.on.withValues(alpha: 0.24),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (exam.status == ExamStatus.draft && !exam.marksOnly) ...[
                MdCard(
                  key: const Key('draftWarning'),
                  child: Text(
                    kPaperDraftWarningAr,
                    style: MdType.body.copyWith(color: c.text),
                  ),
                ),
                const SizedBox(height: MdSpace.s3),
              ],
              if (list.isEmpty)
                const MdEmptyState(title: 'المجموعة لسه من غير طلاب')
              else if (exam.marksOnly)
                _HandMarks(
                  key: ValueKey(exam.id),
                  exam: exam,
                  roster: [for (final s in list) s.student],
                  entries: bySt,
                  results: results,
                )
              else
                MdListGroup(
                  children: [
                    for (final s in list) _row(context, s, bySt[s.student.id]),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
    if (!exam.marksOnly || done == 0) return page;
    return Column(
      children: [
        Expanded(child: page),
        _HandMarksDone(exam: exam, exams: exams),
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

/// The class with a box for each mark. «التالي» on the keyboard saves the mark and moves to the next student; leaving a box
/// saves it too. An emptied box changes nothing: a mark is corrected by typing over it.
class _HandMarks extends StatefulWidget {
  const _HandMarks({
    super.key,
    required this.exam,
    required this.roster,
    required this.entries,
    required this.results,
  });

  final ExamRow exam;
  final List<StudentRow> roster;
  final Map<String, ResultEntry> entries;
  final ExamResultsAccess results;

  @override
  State<_HandMarks> createState() => _HandMarksState();
}

class _HandMarksState extends State<_HandMarks> {
  final _text = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};
  final _errors = <String, String>{};

  /// What was last sent, so leaving a box unchanged sends nothing.
  final _saved = <String, String>{};

  String _markOf(String id) {
    final r = widget.entries[id]?.row;
    return r == null ? '' : markText(r.effectiveScore);
  }

  TextEditingController _textOf(String id) => _text.putIfAbsent(id, () {
    _saved[id] = _markOf(id);
    return TextEditingController(text: _saved[id]);
  });

  FocusNode _focusOf(String id) => _focus.putIfAbsent(id, () {
    final node = FocusNode();
    node.addListener(() {
      if (!node.hasFocus) _save(id);
    });
    return node;
  });

  @override
  void didUpdateWidget(_HandMarks old) {
    super.didUpdateWidget(old);
    // A mark typed on another phone shows here, unless this box is being typed in.
    for (final e in _text.entries) {
      final now = _markOf(e.key);
      if (now.isEmpty || now == _saved[e.key]) continue;
      if (_focus[e.key]?.hasFocus ?? false) continue;
      if (e.value.text.trim() != _saved[e.key]) continue;
      _saved[e.key] = now;
      e.value.text = now;
    }
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    for (final n in _focus.values) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> _save(String id) async {
    final typed = normalizeDigits(_text[id]!.text.trim()).replaceAll(',', '.');
    if (typed.isEmpty || typed == _saved[id]) {
      // A mark can be changed, not taken back: an emptied box shows it again.
      if (typed.isEmpty) _text[id]!.text = _saved[id] ?? '';
      if (_errors.remove(id) != null && mounted) setState(() {});
      return;
    }
    final before = _saved[id];
    _saved[id] = typed;
    String? error;
    try {
      await widget.results.recordPaper(
        examId: widget.exam.id,
        studentId: id,
        answers: const [],
        overrideScoreText: typed,
        totalMarks: widget.exam.paperTotal!,
        setHasEssays: false,
      );
    } on ExamResultInputError catch (e) {
      error = e.code == 'marks_exceed_exam'
          ? 'أكبر من ${markText(widget.exam.paperTotal!)}'
          : e.messageAr;
    } on Object {
      error = kGenericErrorAr;
    }
    if (error != null) _saved[id] = before ?? '';
    if (!mounted) return;
    setState(() {
      if (error == null) {
        _errors.remove(id);
      } else {
        _errors[id] = error;
      }
    });
  }

  @override
  Widget build(BuildContext context) => MdListGroup(
    children: [
      for (final (i, s) in widget.roster.indexed)
        _line(context, s, last: i == widget.roster.length - 1),
    ],
  );

  Widget _line(BuildContext context, StudentRow s, {required bool last}) {
    final c = MdColors.of(context);
    final online = widget.entries[s.id]?.row.source == ResultSource.online;
    final error = _errors[s.id];
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MdType.titleM.copyWith(color: c.text, height: 1.25),
                ),
                if (error != null)
                  Text(
                    error,
                    key: Key('markError:${s.id}'),
                    style: MdType.bodyS.copyWith(color: c.warn),
                  ),
              ],
            ),
          ),
          const SizedBox(width: MdSpace.s3),
          if (online)
            const MdPill(label: 'حلّ أونلاين')
          else
            SizedBox(
              width: 92,
              child: TextField(
                key: Key('mark:${s.id}'),
                controller: _textOf(s.id),
                focusNode: _focusOf(s.id),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: last
                    ? TextInputAction.done
                    : TextInputAction.next,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.center,
                style: MdType.titleL.copyWith(color: c.text),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '—',
                  contentPadding: EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shows the marks to the families, then offers to send them. Needs `run_exams` for the first and `send_whatsapp` for the
/// second; a user with neither has no bar.
class _HandMarksDone extends StatelessWidget {
  const _HandMarksDone({required this.exam, required this.exams});

  final ExamRow exam;
  final ExamsAccess exams;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final finished = exam.status == ExamStatus.finished;
    final Widget button;
    if (!finished && context.can(kRunExams)) {
      button = MdButton(
        key: const Key('publishMarks'),
        label: 'خلّصت، اعرض النتيجة للأهالي',
        icon: Icons.check_rounded,
        expand: true,
        onPressed: () async {
          FocusManager.instance.primaryFocus?.unfocus();
          final messenger = ScaffoldMessenger.maybeOf(context);
          try {
            await exams.setStatus(exam.id, ExamStatus.finished);
            messenger?.showSnackBar(
              const SnackBar(content: Text('النتيجة ظهرت لأولياء الأمور')),
            );
          } on Object {
            messenger?.showSnackBar(
              const SnackBar(content: Text(kGenericErrorAr)),
            );
          }
        },
      );
    } else if (finished &&
        context.can(kWhatsAppPermission) &&
        context.can(kViewResults)) {
      button = MdButton(
        key: const Key('sendMarks'),
        label: 'ابعت النتيجة على واتساب',
        icon: Icons.chat_outlined,
        expand: true,
        onPressed: () =>
            context.push<void>(sendRoute(SendTo.results, examId: exam.id)),
      );
    } else {
      return const SizedBox.shrink();
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
        child: button,
      ),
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
  _SheetData(this.exam, this.file, this.sheet, this.copy, this.result);

  final ExamRow exam;
  final ExamQuestionFile file;

  /// The paper in the student's own order.
  final PaperSheet sheet;
  final PaperCopy? copy;
  final ExamResultRow? result;

  /// How many models it can be printed in; 1 or none leaves nothing to ask.
  late final int models = paperModelsOf(exam, file);

  /// An English paper has A, B, C on it.
  late final bool latin = paperReadsLeft(file);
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

  /// The printed model on the desk (null: the student's own order), and whether it is known. An exam printed in models is
  /// not marked before that: the letters mean something else on each.
  int? _model;
  bool _modelKnown = false;

  /// The other papers this student could have had.
  final _sheets = <int, PaperSheet>{};

  PaperSheet _sheetOf(_SheetData d) => _model == null
      ? d.sheet
      : _sheets[_model!] ??= PaperSheet.build(
          exam: d.exam,
          file: d.file,
          studentId: widget.studentId,
          model: _model,
        );

  /// Another model: what was picked stays the same answer, under its letter there.
  void _setModel(_SheetData d, int? model) => setState(() {
    final before = {for (final q in _sheetOf(d).questions) q.question.id: q};
    final picked = {
      for (final e in _picked.entries)
        e.key: before[e.key]?.originalOf(e.value),
    };
    _model = model;
    _modelKnown = true;
    _picked.clear();
    for (final q in _sheetOf(d).questions) {
      final original = picked[q.question.id];
      final printed = original == null ? null : q.printedOf(original);
      if (printed != null) _picked[q.question.id] = printed;
    }
  });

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
    return _SheetData(exam, file, sheet, copy, result);
  }

  void _seed(_SheetData d) {
    if (_seeded) return;
    _seeded = true;
    final copy = d.copy;
    _model = copy?.model ?? d.result?.paperModel;
    _modelKnown = d.models <= 1 || copy != null || d.result != null;
    if (copy == null) return;
    for (final a in copy.answers) {
      final pq = _sheetOf(
        d,
      ).questions.where((q) => q.question.id == a.questionId);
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
    if (copy.overrideScore != null) {
      _override.text = markText(Marks.parse(copy.overrideScore!));
    }
  }

  Future<void> _save(_SheetData d) async {
    setState(() => _busy = true);
    final answers = <PaperAnswer>[];
    for (final q in _sheetOf(d).questions) {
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
        model: _model,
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
      appBar: const MdAppBar(title: 'ورقة الطالب', section: MdSection.exam),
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
                        title: 'مقدرناش نحمّل الأسئلة',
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

  Widget _models(BuildContext context, _SheetData d) => _ModelPicker(
    models: d.models,
    latin: d.latin,
    model: _model,
    known: _modelKnown,
    onPick: (m) => _setModel(d, m),
  );

  Widget _body(BuildContext context, _SheetData d) {
    final c = MdColors.of(context);
    final online = d.result?.source == ResultSource.online;
    final on = MdSection.exam.on;
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.exam,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StreamBuilder<StudentEntry?>(
                stream: widget.students?.watchOne(widget.studentId),
                builder: (context, s) => Text(
                  s.data?.student.name ?? kUnknownStudentAr,
                  style: MdType.displayL.copyWith(color: on),
                ),
              ),
              const SizedBox(height: MdSpace.s1),
              Text(
                'الدرجة الكلية: ${markText(d.sheet.total)}',
                key: const Key('paperTotal'),
                style: MdType.body.copyWith(color: on),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
        if (d.exam.status == ExamStatus.draft) ...[
          MdCard(
            key: const Key('draftWarning'),
            child: Text(
              kPaperDraftWarningAr,
              style: MdType.body.copyWith(color: c.text),
            ),
          ),
          const SizedBox(height: MdSpace.s3),
        ],
        if (online) ...[
          MdCard(
            key: const Key('onlineLocked'),
            child: Text(
              errorMessageAr('result_is_online'),
              style: MdType.body.copyWith(color: c.text),
            ),
          ),
          const SizedBox(height: MdSpace.s3),
        ],
        if (d.models > 1 && !online) ...[
          _models(context, d),
          const SizedBox(height: MdSpace.s3),
        ],
        for (final q
            in _modelKnown || online
                ? _sheetOf(d).questions
                : const <PaperQuestion>[])
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
            child: _QuestionBox(
              pq: q,
              letters: d.latin ? kLatinOptionLetters : kOptionLetters,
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
        if (!_modelKnown && !online)
          const SizedBox.shrink()
        else if (d.sheet.hasEssays)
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
          onPressed: _busy || online || !_modelKnown ? null : () => _save(d),
        ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Which printed paper the student had.
class _ModelPicker extends StatelessWidget {
  const _ModelPicker({
    required this.models,
    required this.latin,
    required this.model,
    required this.known,
    required this.onPick,
  });

  final int models;
  final bool latin;
  final int? model;
  final bool known;
  final ValueChanged<int?> onPick;

  @override
  Widget build(BuildContext context) => MdCard(
    key: const Key('modelPicker'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          known ? 'النموذج' : 'مكتوب على ورقته نموذج إيه؟',
          style: MdType.titleM.copyWith(color: MdColors.of(context).text),
        ),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (var m = 1; m <= models; m++)
              MdChip(
                key: Key('model:$m'),
                label: modelLetter(m, latin: latin),
                selected: known && model == m,
                onTap: () => onPick(m),
              ),
            MdChip(
              key: const Key('model:own'),
              label: 'ورقة باسمه',
              selected: known && model == null,
              onTap: () => onPick(null),
            ),
          ],
        ),
      ],
    ),
  );
}

class _QuestionBox extends StatelessWidget {
  const _QuestionBox({
    required this.pq,
    required this.letters,
    required this.picked,
    required this.numeric,
    required this.enabled,
    required this.onPick,
    required this.onNumeric,
  });

  final PaperQuestion pq;
  final List<String> letters;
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
                  'سؤال ${pq.number}',
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              Wrap(
                spacing: MdSpace.s1,
                children: [
                  if (pq.bonus)
                    const MdPill(label: 'إضافي', tone: MdPillTone.caution),
                  if (q.cancelled)
                    const MdPill(label: 'ملغي', tone: MdPillTone.warn),
                  MdPill(label: marksAr(markText(q.marks))),
                ],
              ),
            ],
          ),
          if (q.text != null) ...[
            const SizedBox(height: MdSpace.s1),
            MdReadText(
              q.text!,
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
          ],
          const SizedBox(height: MdSpace.s2),
          if (q.type == QuestionType.mcq)
            Wrap(
              spacing: MdSpace.s2,
              children: [
                for (var p = 0; p < pq.optionCount && p < 6; p++)
                  ChoiceChip(
                    key: Key('opt:${q.id}:$p'),
                    label: Text(letters[p]),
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
                  label: const Text('صح'),
                  selected: numeric == true,
                  onSelected: enabled ? (_) => onNumeric(true) : null,
                ),
                ChoiceChip(
                  key: Key('num:${q.id}:false'),
                  label: const Text('غلط'),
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
