import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/students_repository.dart';
import '../sessions/session_board.dart';
import 'homework_labels.dart';

/// Homework marking for one group and day. Viewing needs `view_homework`; the
/// buttons and mark-all need `mark_homework` (fail closed).
class HomeworkPage extends StatefulWidget {
  const HomeworkPage({
    super.key,
    required this.homework,
    required this.students,
    required this.groups,
    this.initialDate,
    this.initialGroupId,
  });

  final HomeworkAccess homework;
  final StudentsAccess students;
  final GroupsAccess groups;

  /// `YYYY-MM-DD`; the tenant's today when null.
  final String? initialDate;

  /// The group to open on.
  final String? initialGroupId;

  @override
  State<HomeworkPage> createState() => _HomeworkPageState();
}

class _HomeworkPageState
    extends SessionBoardState<HomeworkPage, HomeworkEntry> {
  String _query = '';

  @override
  GroupsAccess get groupsAccess => widget.groups;
  @override
  StudentsAccess get studentsAccess => widget.students;
  @override
  String? get initialDate => widget.initialDate;
  @override
  String? get initialGroupId => widget.initialGroupId;
  @override
  MdSection get daySection => MdSection.homework;
  @override
  Future<String> readToday() => widget.homework.today();
  @override
  Stream<List<HomeworkEntry>> watchMarks(String groupId, String date) =>
      widget.homework.watchSession(groupId, date);
  @override
  String studentIdOf(HomeworkEntry entry) => entry.row.studentId;

  Future<void> _toggle(StudentRow s, HomeworkStatus status) => run(() async {
    final g = groupId!;
    final d = date!;
    if (marks[s.id]?.row.status == status) {
      await widget.homework.clear(studentId: s.id, groupId: g, date: d);
    } else {
      await widget.homework.mark(
        studentId: s.id,
        groupId: g,
        date: d,
        status: status,
      );
    }
  });

  Future<void> _markAllDone() => run(() async {
    for (final s in roster) {
      if (marks.containsKey(s.id)) continue;
      await widget.homework.mark(
        studentId: s.id,
        groupId: groupId!,
        date: date!,
        status: HomeworkStatus.done,
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewHomework)) {
      return const Center(
        child: MdEmptyState(
          title: 'غير متاح',
          body: 'ليس لديك صلاحية عرض الواجب.',
        ),
      );
    }
    final c = MdColors.of(context);
    final canMark = context.can(kMarkHomework);
    final shown = [
      for (final s in roster)
        if (studentMatches(s, _query)) s,
    ];
    final missing = [
      for (final s in roster)
        if (!marks.containsKey(s.id)) s,
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        if (groups.isEmpty)
          const MdEmptyState(
            icon: Icons.layers_outlined,
            title: 'لا توجد مجموعات',
            body: 'أضف مجموعة أولًا لتسجيل الواجب.',
          )
        else ...[
          MdBand(
            section: MdSection.homework,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Builder(builder: buildDayStepper),
                const SizedBox(height: MdSpace.s3),
                MdSearchField(
                  key: const Key('search'),
                  hint: 'اسم الطالب',
                  onChanged: (v) => setState(() => _query = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: MdSpace.s3),
          if (dateError != null) buildDateError(context),
          buildGroupChips(),
          const SizedBox(height: MdSpace.s3),
          if (missing.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
              child: MdCard(
                key: const Key('missingBanner'),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'لم يُسجَّل واجب ${missing.length} من ${roster.length}',
                        style: MdType.bodyStrong.copyWith(color: c.text),
                      ),
                    ),
                    if (canMark)
                      MdButton(
                        key: const Key('markAllDone'),
                        label: 'الكل تم',
                        dense: true,
                        onPressed: busy ? null : _markAllDone,
                      ),
                  ],
                ),
              ),
            ),
          if (roster.isEmpty)
            const MdEmptyState(
              title: 'لا يوجد طلاب في المجموعة',
              body: 'أضف طلابًا إلى هذه المجموعة أولًا.',
            )
          else if (shown.isEmpty)
            const MdEmptyState(title: 'لا يوجد طالب بهذا الاسم'),
          for (final s in shown)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 10),
              child: _StudentRow(
                student: s,
                entry: marks[s.id],
                canMark: canMark,
                busy: busy,
                onTap: (status) => _toggle(s, status),
              ),
            ),
        ],
      ],
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.entry,
    required this.canMark,
    required this.busy,
    required this.onTap,
  });

  final StudentRow student;
  final HomeworkEntry? entry;
  final bool canMark;
  final bool busy;
  final void Function(HomeworkStatus status) onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final current = entry?.row.status;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  student.name,
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              if (entry?.pending ?? false)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
                  child: Icon(Icons.schedule, size: 16, color: c.textMuted),
                ),
              if (!canMark)
                MdPill(
                  label: current == null
                      ? 'لم يُسجَّل'
                      : homeworkLabelAr(current),
                  tone: current == null
                      ? MdPillTone.neutral
                      : homeworkTone(current),
                ),
            ],
          ),
          if (canMark) ...[
            const SizedBox(height: MdSpace.s2),
            Row(
              children: [
                for (final (n, s) in kHomeworkStatuses.indexed) ...[
                  if (n > 0) const SizedBox(width: 6),
                  Expanded(
                    child: _MarkButton(
                      key: Key('mark:${student.id}:${s.wire}'),
                      status: s,
                      selected: current == s,
                      onTap: busy ? null : () => onTap(s),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One mark: outlined until chosen, then solid in the colour of its state.
class _MarkButton extends StatelessWidget {
  const _MarkButton({
    super.key,
    required this.status,
    required this.selected,
    required this.onTap,
  });

  final HomeworkStatus status;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (fill, on) = homeworkFill(c, status);
    final radius = BorderRadius.circular(MdRadius.md);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: mdDuration(context, const Duration(milliseconds: 220)),
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? fill : c.surface,
            borderRadius: radius,
            border: Border.all(color: selected ? fill : c.outline, width: 1.5),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              homeworkLabelAr(status),
              maxLines: 1,
              style: MdType.body.copyWith(
                color: selected ? on : c.text,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
