import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/exam_results_repository.dart';
import '../exams/exam_routes.dart';

/// An exam on paper from here to the marks: freeze the questions, print, mark by camera or by hand, then show the families.
/// Each step is one tap, in the order it is done.
class PaperSteps extends StatelessWidget {
  const PaperSteps({
    super.key,
    required this.exam,
    required this.busy,
    required this.onReady,
    required this.onFinish,
    required this.onDraft,
    required this.onHide,
    this.results,
  });

  final ExamRow exam;
  final bool busy;

  /// Freezes the questions, so that what is printed is what is marked.
  final VoidCallback onReady;

  /// Shows the marks to the families, and takes them back.
  final VoidCallback onFinish;
  final VoidCallback onHide;

  /// Back to choosing questions; offered only until the first paper is marked.
  final VoidCallback onDraft;
  final ExamResultsAccess? results;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (exam.status == ExamStatus.draft) {
      return MdCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('جاهز للطباعة؟', style: MdType.titleM.copyWith(color: c.text)),
            const SizedBox(height: MdSpace.s1),
            Text(
              'الأسئلة هتثبت عشان التصحيح يطابق الورق المطبوع. لو عايز تعدّل بعدها رجّعه مسودة.',
              style: MdType.body.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: MdSpace.s3),
            MdButton(
              key: const Key('paperReady'),
              label: 'جهّزه للطباعة',
              icon: Icons.print_outlined,
              expand: true,
              onPressed: busy || !context.can(kRunExams) ? null : onReady,
            ),
          ],
        ),
      );
    }
    final grade = context.can(kGradeExams);
    final run = context.can(kRunExams);
    final shown = exam.status == ExamStatus.finished;
    return StreamBuilder<List<ResultEntry>>(
      stream: results?.watchForExam(exam.id),
      builder: (context, snap) {
        final done = (snap.data ?? const <ResultEntry>[])
            .where((r) => r.row.source == ResultSource.paper)
            .length;
        void go(String route) => context.push<void>(route);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MdListGroup(
              children: [
                if (run)
                  _step(
                    context,
                    'paperPrint',
                    Icons.print_outlined,
                    'اطبع الورق',
                    'ورق الأسئلة وورقة الإجابة',
                    () => go(examPrintRoute(exam.id)),
                  ),
                if (grade) ...[
                  _step(
                    context,
                    'paperScan',
                    Icons.document_scanner_outlined,
                    'صحّح بالكاميرا',
                    'صوّر ورق الإجابة ورقة ورا ورقة',
                    () => go(examScanRoute(exam.id)),
                  ),
                  _step(
                    context,
                    'paperEntry',
                    Icons.edit_note_rounded,
                    'صحّح ورقة ورقة',
                    done == 0 ? 'من غير كاميرا' : 'اتسجّل $done',
                    () => go(examPaperRoute(exam.id)),
                  ),
                ],
              ],
            ),
            if (run && (shown || done > 0 || exam.status == ExamStatus.ready))
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
                child: done > 0 && !shown
                    ? MdButton(
                        key: const Key('paperFinish'),
                        label: 'خلّصت، اعرض النتيجة للأهالي',
                        icon: Icons.check_rounded,
                        expand: true,
                        onPressed: busy ? null : onFinish,
                      )
                    : shown
                    ? MdButton(
                        key: const Key('paperHide'),
                        label: 'اخفي النتيجة عن الأهالي',
                        kind: MdButtonKind.ghost,
                        expand: true,
                        onPressed: busy ? null : onHide,
                      )
                    : MdButton(
                        key: const Key('paperDraft'),
                        label: 'رجّعه مسودة',
                        kind: MdButtonKind.ghost,
                        expand: true,
                        onPressed: busy ? null : onDraft,
                      ),
              ),
          ],
        );
      },
    );
  }

  Widget _step(
    BuildContext context,
    String key,
    IconData icon,
    String title,
    String note,
    VoidCallback onTap,
  ) => MdListRow(
    key: Key(key),
    title: title,
    subtitle: note,
    leading: MdIconTile(icon, section: MdSection.exam),
    trailing: const Icon(Icons.chevron_right_rounded, size: 22),
    onTap: onTap,
  );
}
