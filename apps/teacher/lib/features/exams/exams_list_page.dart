import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../core/day_label.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/groups_repository.dart';
import 'exam_labels.dart';
import 'exam_routes.dart';
import 'result_labels.dart';

/// المزيد > الامتحانات: the list needs `view_exams`; adding needs `create_exams`
/// (both fail closed).
class ExamsListPage extends StatelessWidget {
  const ExamsListPage({super.key, required this.exams, this.groups});

  final ExamsAccess exams;
  final GroupsAccess? groups;

  @override
  Widget build(BuildContext context) {
    final canAuthor = context.can(kCreateExamsPerm);
    return Scaffold(
      appBar: const MdAppBar(title: 'الامتحانات', section: MdSection.exam),
      body: PermissionGate(
        perm: kViewExams,
        child: Stack(
          children: [
            StreamBuilder<List<ExamEntry>>(
              stream: exams.watchAll(),
              builder: (context, snap) {
                if (snap.hasError) {
                  return const Center(
                    child: MdEmptyState(
                      title: 'مقدرناش نحمّل الامتحانات',
                      body: 'جرّب تاني بعد شوية.',
                    ),
                  );
                }
                final list = snap.data;
                if (list == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (list.isEmpty) {
                  return Center(
                    child: MdEmptyState(
                      icon: Icons.quiz_outlined,
                      section: MdSection.exam,
                      title: 'لسه مفيش امتحانات',
                      body: canAuthor ? 'ضيف أول امتحان عشان تبدأ.' : null,
                    ),
                  );
                }
                return _ExamTiles(list: list, groups: groups);
              },
            ),
            if (canAuthor)
              PositionedDirectional(
                end: MdSpace.s4,
                bottom: MdSpace.s4,
                child: FloatingActionButton.extended(
                  key: const Key('addExam'),
                  onPressed: () => context.push<void>(kNewExamRoute),
                  icon: const Icon(Icons.add),
                  label: const Text('امتحان جديد'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ExamTiles extends StatelessWidget {
  const _ExamTiles({required this.list, required this.groups});

  final List<ExamEntry> list;
  final GroupsAccess? groups;

  @override
  Widget build(BuildContext context) {
    final g = groups;
    return StreamBuilder<List<GroupEntry>>(
      stream: g?.watchAll(),
      builder: (context, snap) {
        final names = {
          for (final e in snap.data ?? const <GroupEntry>[])
            e.group.id: e.group.name,
        };
        return ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(
            MdSpace.s4,
            MdSpace.s4,
            MdSpace.s4,
            MdSpace.s16 * 2,
          ),
          children: [
            MdListGroup(
              children: [
                for (final e in list)
                  MdListRow(
                    leading: _DayTile(e.exam.examDate),
                    title: e.exam.title,
                    subtitle: [
                      ?names[e.exam.groupId],
                      e.exam.marksOnly
                          ? 'من ${markText(e.exam.paperTotal!)}'
                          : questionsAr(e.exam.questionCount),
                      // Each on its own line: together they break wherever the phone is too narrow.
                    ].join('\n'),
                    trailing: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: MdSpace.s1,
                      children: [
                        MdPill(
                          label: examStateLabel(e.exam),
                          tone: examStatusTone(e.exam.status),
                        ),
                        if (e.exam.kind.wire == 'paper' && !e.exam.marksOnly)
                          MdPill(label: examKindLabel(e.exam.kind)),
                        if (e.pending)
                          const MdPill(
                            label: 'لسه بيتزامن',
                            tone: MdPillTone.caution,
                          ),
                      ],
                    ),
                    onTap: () => context.push<void>(examRoute(e.exam.id)),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The exam's day in figures over its month.
class _DayTile extends StatelessWidget {
  const _DayTile(this.date);

  /// `YYYY-MM-DD`
  final String date;

  @override
  Widget build(BuildContext context) {
    final d = DateTime.tryParse(date);
    return d == null
        ? const MdIconTile(Icons.quiz_outlined, section: MdSection.exam)
        : MdDateTile(
            day: '${d.day}',
            month: kMonthsAr[d.month - 1],
            section: MdSection.exam,
          );
  }
}
