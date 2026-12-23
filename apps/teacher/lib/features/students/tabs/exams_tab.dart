import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../data/repos/exam_results_repository.dart';
import '../../../data/repos/exams_repository.dart';
import '../../exams/exam_routes.dart';
import '../../exams/result_labels.dart';
import '../student_tabs.dart';

/// The student's exam results, newest first. Needs `view_results` (fail closed);
/// opening a result also needs `view_exams` (the exams section).
final StudentTab examsTab = StudentTab(
  id: 'exams',
  icon: Icons.quiz_outlined,
  section: MdSection.exam,
  title: 'الامتحانات',
  permission: kViewResults,
  builder: (context, ctx) => ExamsTab(ctx: ctx),
);

class ExamsTab extends StatelessWidget {
  const ExamsTab({super.key, required this.ctx});

  final StudentTabContext ctx;

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewResults)) return const SizedBox.shrink();
    final results = ctx.examResults;
    if (results == null) {
      return const Center(child: Text('الخدمة غير متاحة الآن.'));
    }
    final canOpen = context.can(kViewExams);
    return StreamBuilder<List<ExamEntry>>(
      stream: ctx.exams?.watchAll(),
      builder: (context, ex) {
        final titles = {
          for (final e in ex.data ?? const <ExamEntry>[])
            e.exam.id: e.exam.title,
        };
        return StreamBuilder<List<ResultEntry>>(
          stream: results.watchForStudent(ctx.student.id),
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
            if (list.isEmpty) {
              return const Center(
                child: MdEmptyState(
                  title: 'لا توجد نتائج امتحانات',
                  body: 'هتظهر هنا نتائج الطالب بعد ما يمتحن.',
                ),
              );
            }
            return ListView(
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              children: [
                if (_scored(list).length > 1) ...[
                  _Progress(results: _scored(list), titles: titles),
                  const SizedBox(height: MdSpace.s3),
                ],
                MdListGroup(
                  children: [
                    for (final e in list)
                      MdListRow(
                        key: Key('studentResult:${e.row.examId}'),
                        title: titles[e.row.examId] ?? 'امتحان',
                        subtitle:
                            '${resultSummaryLine(e.row)}'
                            '${e.row.rank == null ? '' : ' · الترتيب ${e.row.rank}'}',
                        onTap: canOpen
                            ? () => context.push<void>(
                                examResultRoute(e.row.examId, ctx.student.id),
                              )
                            : null,
                        trailing: Wrap(
                          spacing: MdSpace.s1,
                          children: [
                            MdPill(
                              label: resultStatusLabel(e.row.status),
                              tone: resultStatusTone(e.row.status),
                            ),
                            if (e.row.essayState == EssayState.pending)
                              const MdPill(
                                label: 'مقالي',
                                tone: MdPillTone.warn,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// The last six results with a known total, oldest first.
List<ExamResultRow> _scored(List<ResultEntry> newestFirst) => [
  for (final e in newestFirst)
    if (!totalUnknown(e.row)) e.row,
].take(6).toList().reversed.toList();

/// The student's level over their last exams, in percent.
class _Progress extends StatelessWidget {
  const _Progress({required this.results, required this.titles});

  final List<ExamResultRow> results;
  final Map<String, String> titles;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'مستوى الدرجات',
            style: MdType.bodyStrong.copyWith(color: c.text),
          ),
          Text(
            'آخر ${results.length} امتحانات، من 100',
            style: MdType.caption.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s3),
          MdColumnChart(
            height: 96,
            color: MdAccent.violet.color,
            semanticsLabel:
                'الدرجات من الأقدم للأحدث: '
                '${results.map(percentShort).join('، ')}',
            columns: [
              for (final r in results)
                (
                  label: titles[r.examId] ?? 'امتحان',
                  fraction: r.percentage.hundredths / 10000,
                  value: percentShort(r).replaceAll('%', ''),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
