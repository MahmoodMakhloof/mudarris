import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/exam_files_repository.dart' show examFilesErrorAr;
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/students_repository.dart';
import 'exam_labels.dart';
import 'exam_routes.dart';
import 'result_labels.dart';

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
  });

  final ExamsAccess exams;
  final ExamResultsAccess results;
  final String examId;
  final StudentsAccess? students;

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
          title: 'اعتماد النتائج؟',
          body:
              'هيتم اعتماد ${ready.length} نتيجة صُحّحت مقالاتها كلها. '
              'النتيجة بتظهر لولي الأمر بعد إنهاء الامتحان.',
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
      _snack('تم الاعتماد.');
    } on Object {
      _snack(kGenericErrorAr);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('النتائج')),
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
                      child: MdEmptyState(title: 'الامتحان غير موجود'),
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
                        child: MdEmptyState(title: 'تعذّر تحميل النتائج'),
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

  Widget _body(
    BuildContext context,
    ExamRow exam,
    List<ResultEntry> list,
    Map<String, String> names,
  ) {
    final c = MdColors.of(context);
    final sorted = _sorted(list, names);
    final ready = [
      for (final e in sorted)
        if (readyToApprove(e.row)) e,
    ];
    final canGrade = context.can(kGradeExams);
    final canApprove = context.can(kCreateExamsPerm);
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        Text(exam.title, style: MdType.titleL.copyWith(color: c.text)),
        const SizedBox(height: MdSpace.s1),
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
          const SizedBox(height: MdSpace.s3),
          Text(
            'النتائج بتظهر لأولياء الأمور بعد إنهاء الامتحان.',
            key: const Key('notFinishedNote'),
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
        ],
        const SizedBox(height: MdSpace.s3),
        _SummaryCard(
          future: _summary,
          onRetry: () {
            setState(() {
              _summary = widget.results.summary(widget.examId);
            });
          },
        ),
        const SizedBox(height: MdSpace.s3),
        if (canGrade && exam.kind == ExamKind.paper)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
            child: MdButton(
              key: const Key('openPaper'),
              label: 'إدخال الأوراق',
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
        const SizedBox(height: MdSpace.s2),
        if (sorted.isEmpty)
          const MdEmptyState(
            title: 'لا توجد نتائج بعد',
            body: 'هتظهر هنا أول ما طالب يسلّم أو تسجّل ورقته.',
          )
        else
          for (final e in sorted)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: _ResultRow(
                key: Key('result:${e.row.studentId}'),
                entry: e,
                name: names[e.row.studentId] ?? kUnknownStudentAr,
                onTap: () => context.push<void>(
                  examResultRoute(widget.examId, e.row.studentId),
                ),
              ),
            ),
      ],
    );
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
                  onPressed: onRetry,
                ),
              ],
            ),
          );
        }
        final s = snap.data;
        if (s == null) {
          return const MdCard(
            child: Center(child: CircularProgressIndicator()),
          );
        }
        String pct(Marks? m) => m == null ? '—' : percentLine(m);
        return MdCard(
          key: const Key('summaryCard'),
          child: Wrap(
            spacing: MdSpace.s4,
            runSpacing: MdSpace.s2,
            children: [
              _Stat('المشاركون', '${s.participants}'),
              _Stat('سلّموا', '${s.submitted + s.timedOut}'),
              _Stat('غائبون', '${s.absent}'),
              _Stat('بيحلّوا', '${s.inProgress}'),
              _Stat('مقالي منتظر', '${s.pendingEssays}'),
              _Stat('المتوسط', pct(s.average)),
              _Stat('الأعلى', pct(s.highest)),
              _Stat('الأدنى', pct(s.lowest)),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: MdType.caption.copyWith(color: c.textMuted)),
        Text(value, style: MdType.titleM.copyWith(color: c.text)),
      ],
    );
  }
}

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
    return MdListRow(
      title: name,
      subtitle:
          '${scoreLine(r)} · ${percentLine(r.percentage)}'
          '${r.rank == null ? '' : ' · الترتيب ${r.rank}'}',
      onTap: onTap,
      trailing: Wrap(
        spacing: MdSpace.s1,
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
            const MdPill(label: 'قيد المزامنة', tone: MdPillTone.gold),
        ],
      ),
    );
  }
}
