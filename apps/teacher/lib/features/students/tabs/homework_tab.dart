import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../core/day_label.dart';
import '../../../data/repos/homework_repository.dart';
import '../../homework/homework_labels.dart';
import '../../sessions/state_counts.dart';
import '../student_tabs.dart';

/// The student's homework history and a quick mark for today. Needs
/// `view_homework`; the quick mark needs `mark_homework` (fail closed).
final StudentTab homeworkTab = StudentTab(
  id: 'homework',
  icon: Icons.assignment_outlined,
  section: MdSection.homework,
  title: 'الواجب',
  permission: kViewHomework,
  builder: (context, ctx) => HomeworkTab(ctx: ctx),
);

class HomeworkTab extends StatefulWidget {
  const HomeworkTab({super.key, required this.ctx});

  final StudentTabContext ctx;

  @override
  State<HomeworkTab> createState() => _HomeworkTabState();
}

class _HomeworkTabState extends State<HomeworkTab> {
  bool _busy = false;

  Future<void> _markToday(HomeworkAccess h, HomeworkStatus status) async {
    final gid = widget.ctx.student.groupId;
    if (gid == null || _busy) return;
    setState(() => _busy = true);
    try {
      await h.mark(
        studentId: widget.ctx.student.id,
        groupId: gid,
        date: await h.today(),
        status: status,
      );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('متحفظش. جرّب تاني.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.ctx.homework;
    if (!context.can(kViewHomework)) return const SizedBox.shrink();
    if (h == null) {
      return const Center(child: Text('مش متاح دلوقتي.'));
    }
    final c = MdColors.of(context);
    final canMark = context.can(kMarkHomework);
    return StreamBuilder<List<HomeworkEntry>>(
      stream: h.watchStudent(widget.ctx.student.id),
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: MdEmptyState(title: 'مقدرناش نحمّل الواجب'),
          );
        }
        final list = snap.data;
        if (list == null) {
          return const Center(child: CircularProgressIndicator());
        }
        int count(HomeworkStatus s) =>
            list.where((e) => e.row.status == s).length;
        return ListView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          children: [
            StateCounts([
              for (final s in kHomeworkStatuses)
                (
                  key: Key('count:${s.wire}'),
                  label: homeworkLabelAr(s),
                  icon: homeworkIcon(s),
                  n: count(s),
                  ink: homeworkInk(c, s),
                  fill: homeworkFill(c, s).$1,
                ),
            ]),
            if (canMark && widget.ctx.student.groupId != null) ...[
              const SizedBox(height: MdSpace.s4),
              Text(
                'تسجيل واجب اليوم',
                style: MdType.titleM.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s2),
              // Two and two: in one line the longer words shrink to nothing on a phone.
              for (final pair in [
                kHomeworkStatuses.sublist(0, 2),
                kHomeworkStatuses.sublist(2),
              ])
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: Row(
                    spacing: MdSpace.s2,
                    children: [
                      for (final s in pair)
                        Expanded(
                          child: MdButton(
                            key: Key('today:${s.wire}'),
                            label: homeworkLabelAr(s),
                            kind: MdButtonKind.ghost,
                            dense: true,
                            expand: true,
                            onPressed: _busy ? null : () => _markToday(h, s),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: MdSpace.s4),
            if (list.isEmpty) const MdEmptyState(title: 'لسه مفيش واجب متسجّل'),
            MdListGroup(
              children: [
                for (final e in list)
                  MdListRow(
                    title: dayLabelAr(e.row.date),
                    trailing: MdPill(
                      label: homeworkLabelAr(e.row.status),
                      tone: homeworkTone(e.row.status),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
