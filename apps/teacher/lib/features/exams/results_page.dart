import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/exam_files_repository.dart' show examFilesErrorAr;
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_words.dart' show chatPickerUri;
import '../money/receipt_share.dart' show LinkLauncher, launchExternal;
import '../whatsapp/send_sheet.dart' show kWhatsAppOpenFailedAr;
import '../whatsapp/whatsapp_routes.dart';
import 'exam_labels.dart';
import 'exam_routes.dart';
import 'result_labels.dart';
import 'top_students.dart';

/// The results of one exam: the server summary, one row per student, the entry
/// points to paper sheets and essay grading, and "approve the ready ones".
/// Needs `view_results` (fails closed); approving needs `create_exams`, the
/// grading entries need `grade_exams`.
class ResultsPage extends StatefulWidget {
  const ResultsPage({
    super.key,
    required this.exams,
    required this.results,
    required this.examId,
    this.students,
    this.profile,
    this.launch,
  });

  final ExamsAccess exams;
  final ExamResultsAccess results;
  final String examId;
  final StudentsAccess? students;

  /// Signs the list of the best.
  final ProfileAccess? profile;
  final LinkLauncher? launch;

  @override
  State<ResultsPage> createState() => _ResultsPageState();
}

class _ResultsPageState extends State<ResultsPage> {
  late Future<ResultsSummary> _summary = widget.results.summary(widget.examId);
  bool _busy = false;

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _approve(List<ResultEntry> ready) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'اعتماد النتايج؟',
          body:
              'هتتعتمد ${ready.length} نتيجة كل مقالاتها اتصحّحت. '
              'النتيجة بتظهر لولي الأمر بعد ما تنهي الامتحان.',
          actions: [
            MdButton(
              label: 'إلغاء',
              kind: MdButtonKind.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            MdButton(
              key: const Key('confirmApprove'),
              label: 'اعتماد',
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.results.approve(widget.examId, [
        for (final e in ready) e.row.studentId,
      ]);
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
      appBar: const MdAppBar(title: 'النتايج', section: MdSection.exam),
      body: PermissionGate(
        perm: kViewResults,
        child: StreamBuilder<ExamEntry?>(
          stream: widget.exams.watchOne(widget.examId),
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
              stream: widget.students?.watch(),
              builder: (context, stuSnap) {
                final names = studentNames(stuSnap.data ?? const []);
                return StreamBuilder<List<ResultEntry>>(
                  stream: widget.results.watchForExam(widget.examId),
                  builder: (context, snap) {
                    if (snap.hasError) {
                      return const Center(
                        child: MdEmptyState(title: 'مقدرناش نحمّل النتايج'),
                      );
                    }
                    final list = snap.data;
                    if (list == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return _body(context, exam, list, names);
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }

  List<ResultEntry> _sorted(List<ResultEntry> list, Map<String, String> names) {
    final out = [...list];
    out.sort((a, b) {
      final ra = a.row.rank;
      final rb = b.row.rank;
      if (ra != rb) {
        if (ra == null) return 1;
        if (rb == null) return -1;
        return ra.compareTo(rb);
      }
      return (names[a.row.studentId] ?? '').compareTo(
        names[b.row.studentId] ?? '',
      );
    });
    return out;
  }

  /// The best of the exam on the group's own chat, which the teacher picks in WhatsApp.
  Future<void> _sendTop(
    ExamRow exam,
    List<ResultEntry> list,
    Map<String, String> names,
  ) async {
    var ok = false;
    try {
      final row = await widget.profile!.watch().firstWhere((r) => r != null);
      final text = topStudentsAr(
        exam: exam,
        results: list,
        names: names,
        copy: TeacherCopy(row!),
      );
      ok = await (widget.launch ?? launchExternal)(chatPickerUri(text!));
    } on Object {
      // Said below.
    }
    if (!ok && mounted) _snack(kWhatsAppOpenFailedAr);
  }

  Widget _body(
    BuildContext context,
    ExamRow exam,
    List<ResultEntry> list,
    Map<String, String> names,
  ) {
    final sorted = _sorted(list, names);
    final ready = [
      for (final e in sorted)
        if (readyToApprove(e.row)) e,
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.exam,
          overlap: _SummaryCard(
            future: _summary,
            onRetry: () {
              setState(() {
                _summary = widget.results.summary(widget.examId);
              });
            },
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                exam.title,
                style: MdType.displayL.copyWith(color: MdSection.exam.on),
              ),
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: MdSpace.s1,
                children: [
                  MdPill(
                    label: examStatusLabel(exam.status),
                    tone: examStatusTone(exam.status),
                  ),
                  MdPill(label: examKindLabel(exam.kind)),
                ],
              ),
              if (exam.status != ExamStatus.finished) ...[
                const SizedBox(height: MdSpace.s2),
                Text(
                  'النتايج بتظهر لأولياء الأمور بعد ما تنهي الامتحان.',
                  key: const Key('notFinishedNote'),
                  style: MdType.body.copyWith(color: MdSection.exam.on),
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
            children: _below(exam, sorted, ready, names),
          ),
        ),
      ],
    );
  }

  List<Widget> _below(
    ExamRow exam,
    List<ResultEntry> sorted,
    List<ResultEntry> ready,
    Map<String, String> names,
  ) {
    final canGrade = context.can(kGradeExams);
    final canApprove = context.can(kCreateExamsPerm);
    return [
      const SizedBox(height: MdSpace.s3),
      if (canGrade && exam.kind == ExamKind.paper)
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
          child: MdButton(
            key: const Key('openPaper'),
            label: exam.marksOnly ? 'رصد الدرجات' : 'سجّل الورق',
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: () => context.push<void>(examPaperRoute(exam.id)),
          ),
        ),
      if (canGrade && exam.essayCount > 0)
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
          child: MdButton(
            key: const Key('openEssays'),
            label: 'تصحيح الأسئلة المقالية',
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: () => context.push<void>(examEssaysRoute(exam.id)),
          ),
        ),
      if (canApprove && ready.isNotEmpty)
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
          child: MdButton(
            key: const Key('approveReady'),
            label: 'اعتماد الجاهز (${ready.length})',
            expand: true,
            onPressed: _busy ? null : () => _approve(ready),
          ),
        ),
      if (exam.status == ExamStatus.finished &&
          sorted.isNotEmpty &&
          context.can(kWhatsAppPermission))
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
          child: MdButton(
            key: const Key('sendResults'),
            label: 'ابعت النتيجة لأولياء الأمور',
            icon: Icons.chat_outlined,
            kind: canApprove && ready.isNotEmpty
                ? MdButtonKind.secondary
                : MdButtonKind.primary,
            expand: true,
            onPressed: () =>
                context.push<void>(sendRoute(SendTo.results, examId: exam.id)),
          ),
        ),
      if (exam.status == ExamStatus.finished &&
          widget.profile != null &&
          hasTopStudents(sorted, names) &&
          context.can(kWhatsAppPermission))
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
          child: MdButton(
            key: const Key('sendTop'),
            label: 'الأوائل على جروب المجموعة',
            icon: Icons.emoji_events_outlined,
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: () => _sendTop(exam, sorted, names),
          ),
        ),
      const SizedBox(height: MdSpace.s2),
      if (sorted.isEmpty)
        const MdEmptyState(
          title: 'لسه مفيش نتايج',
          body: 'هتظهر هنا أول ما طالب يسلّم أو تسجّل ورقته.',
        )
      else
        MdListGroup(
          children: [
            for (final e in sorted)
              _ResultRow(
                key: Key('result:${e.row.studentId}'),
                entry: e,
                name: names[e.row.studentId] ?? kUnknownStudentAr,
                onTap: () => context.push<void>(
                  examResultRoute(widget.examId, e.row.studentId),
                ),
              ),
          ],
        ),
    ];
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.future, required this.onRetry});

  final Future<ResultsSummary> future;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return FutureBuilder<ResultsSummary>(
      future: future,
      builder: (context, snap) {
        if (snap.hasError) {
          return MdCard(
            raised: true,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    examFilesErrorAr(snap.error!),
                    key: const Key('summaryError'),
                    style: MdType.bodyS.copyWith(color: c.textMuted),
                  ),
                ),
                MdButton(
                  key: const Key('retrySummary'),
                  label: 'إعادة',
                  kind: MdButtonKind.ghost,
                  dense: true,
                  onPressed: onRetry,
                ),
              ],
            ),
          );
        }
        final s = snap.data;
        if (s == null) {
          return const MdCard(
            raised: true,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        String pct(Marks? m) => m == null ? '—' : percentLine(m);
        return MdCard(
          key: const Key('summaryCard'),
          raised: true,
          child: Column(
            spacing: MdSpace.s3,
            children: [
              Row(
                children: [
                  _Stat('المتوسط', pct(s.average)),
                  _Stat('الأعلى', pct(s.highest)),
                  _Stat('الأدنى', pct(s.lowest)),
                ],
              ),
              Row(
                children: [
                  _Stat('سلّموا', '${s.submitted + s.timedOut}'),
                  _Stat('بيحلّوا', '${s.inProgress}'),
                  _Stat('غابوا', '${s.absent}'),
                ],
              ),
              Row(
                children: [
                  _Stat('المشتركين', '${s.participants}'),
                  _Stat('مقالي منتظر', '${s.pendingEssays}'),
                  const Spacer(),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: MdType.titleL.copyWith(color: c.text, height: 1.3),
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

/// One student: the place in the class, the name and the mark over a bar of it. The first place has the solid colour.
class _ResultRow extends StatelessWidget {
  const _ResultRow({
    super.key,
    required this.entry,
    required this.name,
    required this.onTap,
  });

  final ResultEntry entry;
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = entry.row;
    final c = MdColors.of(context);
    final violet = MdSection.exam.color;
    final first = r.rank == 1;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 13, 16, 13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 30,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  r.rank == null ? '—' : '${r.rank}',
                  semanticsLabel: r.rank == null ? null : 'الترتيب ${r.rank}',
                  style: MdType.titleL.copyWith(color: c.ink(violet)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MdType.titleM.copyWith(
                            color: c.text,
                            height: 1.25,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        scoreLine(r),
                        style: MdType.titleM.copyWith(color: c.text),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  MdProgressBar(
                    value: r.percentage.hundredths / 10000,
                    height: 14,
                    color: first ? violet : c.tint2(violet),
                    track: c.tint(violet),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          totalUnknown(r) ? '' : percentLine(r.percentage),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MdType.bodyS.copyWith(color: c.textMuted),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(flex: 4, child: _pills(r)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pills(ExamResultRow r) => Wrap(
    alignment: WrapAlignment.end,
    spacing: MdSpace.s1,
    runSpacing: MdSpace.s1,
    children: [
      MdPill(
        label: resultStatusLabel(r.status),
        tone: resultStatusTone(r.status),
      ),
      if (r.source == ResultSource.paper) const MdPill(label: 'ورقي'),
      if (r.essayState == EssayState.pending)
        const MdPill(label: 'مقالي', tone: MdPillTone.warn),
      if (r.essayState == EssayState.approved)
        const MdPill(label: 'معتمد', tone: MdPillTone.ok),
      if (entry.pending)
        const MdPill(label: 'لسه بيتزامن', tone: MdPillTone.caution),
    ],
  );
}
