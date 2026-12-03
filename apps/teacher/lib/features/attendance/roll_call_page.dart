import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/students_repository.dart';
import '../sessions/session_board.dart';
import 'attendance_labels.dart';
import 'attendance_routes.dart';

/// Roll call for one group and day. Viewing needs `view_attendance`; the buttons,
/// mark-all and the door scanner need `mark_attendance` (fail closed).
class RollCallPage extends StatefulWidget {
  const RollCallPage({
    super.key,
    required this.attendance,
    required this.students,
    required this.groups,
    this.initialDate,
  });

  final AttendanceAccess attendance;
  final StudentsAccess students;
  final GroupsAccess groups;

  /// `YYYY-MM-DD`; the tenant's today when null.
  final String? initialDate;

  @override
  State<RollCallPage> createState() => _RollCallPageState();
}

class _RollCallPageState
    extends SessionBoardState<RollCallPage, AttendanceEntry> {
  @override
  GroupsAccess get groupsAccess => widget.groups;
  @override
  StudentsAccess get studentsAccess => widget.students;
  @override
  String? get initialDate => widget.initialDate;
  @override
  Future<String> readToday() => widget.attendance.today();
  @override
  Stream<List<AttendanceEntry>> watchMarks(String groupId, String date) =>
      widget.attendance.watchSession(groupId, date);
  @override
  String studentIdOf(AttendanceEntry entry) => entry.row.studentId;

  Future<void> _toggle(StudentRow s, AttendanceStatus status) => run(() async {
    final g = groupId!;
    final d = date!;
    if (marks[s.id]?.row.status == status) {
      await widget.attendance.clear(studentId: s.id, groupId: g, date: d);
    } else {
      await widget.attendance.mark(
        studentId: s.id,
        groupId: g,
        date: d,
        status: status,
      );
    }
  });

  Future<void> _markAllPresent() => run(() async {
    for (final s in roster) {
      if (marks.containsKey(s.id)) continue;
      await widget.attendance.mark(
        studentId: s.id,
        groupId: groupId!,
        date: date!,
        status: AttendanceStatus.present,
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewAttendance)) {
      return const Center(
        child: MdEmptyState(
          title: 'غير متاح',
          body: 'ليس لديك صلاحية عرض الحضور.',
        ),
      );
    }
    final c = MdColors.of(context);
    final canMark = context.can(kMarkAttendance);
    final missing = [
      for (final s in roster)
        if (!marks.containsKey(s.id)) s,
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        if (groups.isEmpty)
          const MdEmptyState(
            title: 'لا توجد مجموعات',
            body: 'أضف مجموعة أولًا لتسجيل الحضور.',
          )
        else ...[
          ...buildFilters(context),
          if (canMark)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
              child: MdButton(
                key: const Key('openScan'),
                label: 'مسح كارت الطالب',
                icon: Icons.qr_code_scanner,
                kind: MdButtonKind.secondary,
                expand: true,
                onPressed: () => context.push(kAttendanceScanRoute),
              ),
            ),
          if (missing.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
              child: MdCard(
                key: const Key('missingBanner'),
                child: Row(
                  children: [
                    Icon(Icons.pending_actions_outlined, color: c.warn),
                    const SizedBox(width: MdSpace.s3),
                    Expanded(
                      child: Text(
                        'لم يُسجَّل حضور ${missing.length} من ${roster.length}',
                        style: MdType.body.copyWith(color: c.text),
                      ),
                    ),
                    if (canMark)
                      MdButton(
                        key: const Key('markAllPresent'),
                        label: 'الكل حاضر',
                        kind: MdButtonKind.ghost,
                        onPressed: busy ? null : _markAllPresent,
                      ),
                  ],
                ),
              ),
            ),
          if (roster.isEmpty)
            const MdEmptyState(
              title: 'لا يوجد طلاب في المجموعة',
              body: 'أضف طلابًا إلى هذه المجموعة أولًا.',
            ),
          for (final s in roster)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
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
  final AttendanceEntry? entry;
  final bool canMark;
  final bool busy;
  final void Function(AttendanceStatus status) onTap;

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
                  style: MdType.body.copyWith(color: c.text),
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
                      : statusLabelAr(current),
                  tone: current == null
                      ? MdPillTone.neutral
                      : statusTone(current),
                ),
            ],
          ),
          if (canMark) ...[
            const SizedBox(height: MdSpace.s2),
            Row(
              children: [
                for (final s in kMarkStatuses)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: MdSpace.s2,
                      ),
                      child: MdButton(
                        key: Key('mark:${student.id}:${s.wire}'),
                        label: statusLabelAr(s),
                        kind: current == s
                            ? MdButtonKind.primary
                            : MdButtonKind.ghost,
                        onPressed: busy ? null : () => onTap(s),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
