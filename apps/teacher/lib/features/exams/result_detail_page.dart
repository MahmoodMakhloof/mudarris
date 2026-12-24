import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/exam_files_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/marks_input.dart';
import '../../data/repos/students_repository.dart';
import '../whatsapp/send_sheet.dart';
import '../whatsapp/templates_repository.dart';
import 'answer_sheet.dart';
import 'exam_routes.dart';
import 'result_labels.dart';

/// One student's result in one exam: the totals, the teacher bonus, approval and
/// the essay answers. Needs `view_results`; the bonus needs `grade_exams` and
/// approving needs `create_exams` (fail closed). The questions come from the cached
/// files when this device has them; without them the answers show by number.
class ResultDetailPage extends StatefulWidget {
  const ResultDetailPage({
    super.key,
    required this.exams,
    required this.results,
    required this.examId,
    required this.studentId,
    this.students,
    this.files,
  });

  final ExamsAccess exams;
  final ExamResultsAccess results;
  final String examId;
  final String studentId;
  final StudentsAccess? students;
  final ExamFilesAccess? files;

  @override
  State<ResultDetailPage> createState() => _ResultDetailPageState();
}

/// The exam and its question files, as far as this device can have them.
typedef _Paper = ({
  ExamRow? exam,
  ExamQuestionFile? questions,
  Map<String, ExamFileQuestion> known,
});

class _ResultDetailPageState extends State<ResultDetailPage> {
  late final Future<_Paper> _paper = _load();
  bool _busy = false;

  Future<_Paper> _load() async {
    final files = widget.files;
    ExamRow? exam;
    try {
      exam = (await widget.exams.watchOne(widget.examId).first)?.exam;
    } on Object {
      // Without the exam the answers show in its own order.
    }
    if (files == null) {
      return (
        exam: exam,
        questions: null,
        known: const <String, ExamFileQuestion>{},
      );
    }
    Future<ExamQuestionFile?> read(
      Future<ExamQuestionFile> Function() from,
    ) async {
      try {
        return await from();
      } on Object {
        return null;
      }
    }

    // The file is here on the phone that ran the exam. Another one gets it when it is online and allowed to; without
    // it the answers show by number.
    final questions =
        await read(
          () => files.readLocal(widget.examId, ExamFileSet.questions),
        ) ??
        await read(() => files.questions(widget.examId));
    final essays = questions != null
        ? null
        : await read(() => files.readLocal(widget.examId, ExamFileSet.essays));
    return (
      exam: exam,
      questions: questions,
      known: <String, ExamFileQuestion>{
        for (final q
            in (questions ?? essays)?.questions ?? const <ExamFileQuestion>[])
          q.id: q,
      },
    );
  }

  void _snack(String m) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(m)));

  Future<void> _bonus(ExamResultRow r) async {
    final text = await showDialog<String>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => _BonusDialog(
        initial: r.manualBonus.hundredths == 0 ? '' : markText(r.manualBonus),
      ),
    );
    if (text == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.results.setBonus(widget.examId, widget.studentId, text);
    } on ExamResultInputError catch (e) {
      _snack(e.messageAr);
    } on Object {
      _snack(kGenericErrorAr);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendResult(ExamResultRow r) async {
    String? title;
    try {
      title = (await widget.exams.watchOne(widget.examId).first)?.exam.title;
    } on Object {
      // The exam name is optional text; the score still goes.
    }
    if (!mounted) return;
    await showSendSheet(
      context,
      // The button is there only for who may send.
      canSend: true,
      studentId: widget.studentId,
      send: SendContext(
        kind: TemplateKind.examResult,
        examName: title,
        score: resultSummaryLine(r),
      ),
    );
  }

  Future<void> _approve() async {
    setState(() => _busy = true);
    try {
      await widget.results.approve(widget.examId, [widget.studentId]);
      _snack('اتعتمدت.');
    } on Object {
      _snack(kGenericErrorAr);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const MdAppBar(title: 'نتيجة الطالب', section: MdSection.exam),
      body: PermissionGate(
        perm: kViewResults,
        child: StreamBuilder<ResultEntry?>(
          stream: widget.results.watchOne(widget.examId, widget.studentId),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: MdEmptyState(title: 'مقدرناش نحمّل النتيجة'),
              );
            }
            if (snap.connectionState == ConnectionState.waiting &&
                !snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final entry = snap.data;
            if (entry == null) {
              return const Center(
                child: MdEmptyState(
                  title: 'الطالب ده مالوش نتيجة',
                  body: 'لسه ما سلّمش ولا اتسجّلت ورقته.',
                ),
              );
            }
            return _body(context, entry);
          },
        ),
      ),
    );
  }

  Widget _body(BuildContext context, ResultEntry entry) {
    final r = entry.row;
    final c = MdColors.of(context);
    final canGrade = context.can(kGradeExams);
    final canApprove = context.can(kCreateExamsPerm);
    final on = MdSection.exam.on;
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.exam,
          overlap: MdCard(
            key: const Key('totals'),
            raised: true,
            child: Column(
              children: [
                _Line('الدرجة قبل الإضافي', markText(r.score)),
                _Line(
                  'الدرجة الإضافية',
                  markText(r.bonus),
                  key: const Key('bonus'),
                ),
                if (r.rank != null) _Line('الترتيب', '${r.rank}'),
                if (r.essaysTotal > 0)
                  _Line(
                    'المقالي المصحَّح',
                    '${r.essaysGraded}/${r.essaysTotal}',
                  ),
              ],
            ),
          ),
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
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: MdSpace.s1,
                runSpacing: MdSpace.s1,
                children: [
                  MdPill(
                    label: resultStatusLabel(r.status),
                    tone: resultStatusTone(r.status),
                  ),
                  if (r.source == ResultSource.paper)
                    const MdPill(label: 'ورقي'),
                  if (r.essayState == EssayState.pending)
                    const MdPill(label: 'مقالي منتظر', tone: MdPillTone.warn),
                  if (r.essayState == EssayState.approved)
                    const MdPill(label: 'معتمد', tone: MdPillTone.ok),
                  if (r.familyVisible)
                    const MdPill(label: 'ظاهر للأهل', tone: MdPillTone.caution),
                  if (entry.pending)
                    const MdPill(
                      label: 'لسه بيتزامن',
                      tone: MdPillTone.caution,
                    ),
                ],
              ),
              const SizedBox(height: MdSpace.s3),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        scoreLine(r),
                        key: const Key('effective'),
                        semanticsLabel: 'الدرجة النهائية ${scoreLine(r)}',
                        style: MdType.hero.copyWith(color: on),
                      ),
                    ),
                  ),
                  if (!totalUnknown(r))
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: MdSpace.s3,
                        bottom: MdSpace.s1,
                      ),
                      child: Text(
                        percentLine(r.percentage),
                        style: MdType.titleL.copyWith(color: on),
                      ),
                    ),
                ],
              ),
              if (!totalUnknown(r)) ...[
                const SizedBox(height: MdSpace.s2),
                MdProgressBar(
                  value: r.percentage.hundredths / 10000,
                  height: 14,
                  color: on,
                  track: on.withValues(alpha: 0.24),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: MdSpace.s4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: MdSpace.s3),
              if (canGrade)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: MdButton(
                    key: const Key('setBonus'),
                    label: 'درجة إضافية',
                    kind: MdButtonKind.secondary,
                    expand: true,
                    onPressed: _busy ? null : () => _bonus(r),
                  ),
                ),
              if (context.can(kSendWhatsapp) &&
                  r.status != ResultStatus.inProgress)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: MdButton(
                    key: const Key('sendResult'),
                    label: 'إرسال النتيجة لولي الأمر',
                    icon: Icons.chat_outlined,
                    kind: MdButtonKind.secondary,
                    expand: true,
                    onPressed: () => _sendResult(r),
                  ),
                ),
              if (canApprove && readyToApprove(r))
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: MdButton(
                    key: const Key('approveOne'),
                    label: 'اعتماد النتيجة',
                    expand: true,
                    onPressed: _busy ? null : _approve,
                  ),
                ),
              if (r.answers.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s4),
                Text('الإجابات', style: MdType.titleM.copyWith(color: c.text)),
                const SizedBox(height: MdSpace.s2),
                FutureBuilder<_Paper>(
                  future: _paper,
                  builder: (context, paper) {
                    final p = paper.data;
                    final list = sheetAnswers(
                      r,
                      exam: p?.exam,
                      questions: p?.questions,
                      known: p?.known ?? const {},
                    );
                    return Column(
                      children: [
                        for (final a in list)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              bottom: MdSpace.s2,
                            ),
                            child: _AnswerCard(a),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s1),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: MdType.body.copyWith(color: c.textMuted)),
          ),
          Text(value, style: MdType.titleM.copyWith(color: c.text)),
        ],
      ),
    );
  }
}

class _AnswerCard extends StatelessWidget {
  const _AnswerCard(this.sheet);

  final SheetAnswer sheet;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final q = sheet.question;
    final answer = sheet.answer;
    final given = sheet.given;
    // The feed hides correctness of non-essays until the exam finishes (R13).
    final correct = answer?.isCorrect;
    final marks = answer?.awardedMarks;
    // Half the marks of an essay is not a wrong answer.
    final part = correct == false && (marks?.hundredths ?? 0) > 0;
    final right = correct == false && !part ? sheet.right : null;
    return MdCard(
      key: Key('answer:${answer?.questionId ?? q?.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'سؤال ${sheet.number}',
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              if (sheet.blank)
                const MdPill(label: 'فاضي')
              else if (correct != null && !part)
                MdPill(
                  label: correct ? 'صح' : 'غلط',
                  tone: correct ? MdPillTone.ok : MdPillTone.warn,
                ),
              if (marks != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: MdSpace.s1),
                  child: MdPill(
                    label: q == null
                        ? markText(marks)
                        : '${markText(marks)}/${markText(q.marks)}',
                    tone: MdPillTone.caution,
                  ),
                ),
            ],
          ),
          if (q?.text != null) ...[
            const SizedBox(height: MdSpace.s1),
            MdReadText(
              q!.text!,
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
          ],
          const SizedBox(height: MdSpace.s1),
          if (sheet.blank)
            Text(given, style: MdType.body.copyWith(color: c.textMuted))
          else
            MdReadText(given, style: MdType.body.copyWith(color: c.text)),
          if (right != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'الصح: ',
                    style: MdType.bodyStrong.copyWith(color: c.ok),
                  ),
                  Expanded(
                    child: MdReadText(
                      right,
                      key: Key('right:${q?.id}'),
                      style: MdType.body.copyWith(color: c.text),
                    ),
                  ),
                ],
              ),
            ),
          if (answer != null && answer.photoIds.isNotEmpty)
            Text(
              '${answer.photoIds.length} صورة مرفقة',
              style: MdType.caption.copyWith(color: c.textMuted),
            ),
          if (answer?.feedback case final note? when note.isNotEmpty)
            Text(
              'ملاحظتك للطالب: $note',
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
        ],
      ),
    );
  }
}

/// Asks for the teacher bonus. It owns its controller and closes with its own
/// context (the dialog lives on the root navigator).
class _BonusDialog extends StatefulWidget {
  const _BonusDialog({required this.initial});

  final String initial;

  @override
  State<_BonusDialog> createState() => _BonusDialogState();
}

class _BonusDialogState extends State<_BonusDialog> {
  late final NormalizingController _text = NormalizingController.money(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final t = _text.text.trim();
    if (parseMarksInput(t) == null) {
      setState(
        () => _error = t.startsWith('-')
            ? const ExamResultInputError('negative_bonus').messageAr
            : errorMessageAr('validation_failed'),
      );
      return;
    }
    Navigator.of(context).pop(t);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(MdSpace.s6),
      child: MdCard(
        padding: const EdgeInsetsDirectional.all(MdSpace.s6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('درجة إضافية', style: MdType.titleM.copyWith(color: c.text)),
            const SizedBox(height: MdSpace.s3),
            MdTextField(
              key: const Key('bonusField'),
              label: 'الدرجة الإضافية',
              controller: _text,
              keyboardType: _text.keyboardType,
              textDirection: TextDirection.ltr,
              error: _error,
              autofocus: true,
            ),
            const SizedBox(height: MdSpace.s4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                MdButton(
                  label: 'إلغاء',
                  kind: MdButtonKind.ghost,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: MdSpace.s2),
                MdButton(
                  key: const Key('saveBonus'),
                  label: 'حفظ',
                  onPressed: _save,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
