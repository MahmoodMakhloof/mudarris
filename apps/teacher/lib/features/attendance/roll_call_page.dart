import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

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
    this.initialGroupId,
  });

  final AttendanceAccess attendance;
  final StudentsAccess students;
  final GroupsAccess groups;

  /// `YYYY-MM-DD`; the tenant's today when null.
  final String? initialDate;

  /// The group to open on.
  final String? initialGroupId;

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
  String? get initialGroupId => widget.initialGroupId;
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

  Future<void> _markAllPresent() async {
    final g = groupId!, d = date!;
    final done = <String>[];
    await run(() async {
      for (final s in [...roster]) {
        if (marks.containsKey(s.id)) continue;
        await widget.attendance.mark(
          studentId: s.id,
          groupId: g,
          date: d,
          status: AttendanceStatus.present,
        );
        done.add(s.id);
      }
    });
    if (done.isEmpty || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('allPresentDone'),
          content: Text('اتسجّل حضور ${done.length}'),
          action: SnackBarAction(
            label: 'تراجع',
            onPressed: () => run(() async {
              for (final id in done) {
                await widget.attendance.clear(
                  studentId: id,
                  groupId: g,
                  date: d,
                );
              }
            }),
          ),
        ),
      );
  }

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
    final canMark = context.can(kMarkAttendance);
    final g = group;
    final hue = g == null ? MdAccent.cyan : groupAccent(g.color, g.id);
    int count(AttendanceStatus s) =>
        roster.where((r) => marks[r.id]?.row.status == s).length;
    final missing = roster.where((s) => !marks.containsKey(s.id)).length;
    return Column(
      children: [
        MdHeader(
          title: g?.name ?? 'الحضور',
          subtitle: g == null ? null : 'تسجيل الحضور',
          color: hue.color,
          on: hue.on,
          below: groups.isEmpty ? null : Builder(builder: buildDayStepper),
          overlap: groups.isEmpty
              ? null
              : _Summary(
                  present: count(AttendanceStatus.present),
                  late: count(AttendanceStatus.late),
                  absent: count(AttendanceStatus.absent),
                  missing: missing,
                ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsetsDirectional.only(top: 12, bottom: 16),
            children: [
              if (groups.isEmpty)
                const MdEmptyState(
                  icon: Icons.layers_outlined,
                  title: 'لا توجد مجموعات',
                  body: 'أضف مجموعة أولًا لتسجيل الحضور.',
                )
              else ...[
                if (dateError != null) buildDateError(context),
                if (groups.length > 1) ...[
                  buildGroupChips(),
                  const SizedBox(height: MdSpace.s3),
                ],
                if (roster.isEmpty)
                  const MdEmptyState(
                    icon: Icons.people_outline_rounded,
                    title: 'لا يوجد طلاب في المجموعة',
                    body: 'أضف طلابًا إلى هذه المجموعة أولًا.',
                  )
                else
                  Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: MdSpace.s4,
                    ),
                    child: MdListGroup(
                      children: [
                        for (final s in roster)
                          _StudentRow(
                            student: s,
                            entry: marks[s.id],
                            hue: hue.color,
                            canMark: canMark,
                            busy: busy,
                            onTap: (status) => _toggle(s, status),
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        if (canMark && groups.isNotEmpty)
          _Actions(
            onScan: () => context.push(kAttendanceScanRoute),
            onAll: missing == 0 ? null : (busy ? () {} : _markAllPresent),
          ),
      ],
    );
  }
}

/// Four counts that roll as marks are made, over a bar in the same colours.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.present,
    required this.late,
    required this.absent,
    required this.missing,
  });

  final int present;
  final int late;
  final int absent;
  final int missing;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final cells = [
      ('حاضر', present, c.ok, c.ok),
      ('متأخر', late, c.caution, c.cautionFill),
      ('غائب', absent, c.warn, c.warnFill),
      ('لم يُسجَّل', missing, c.text, c.idle),
    ];
    return MdCard(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 12, 14),
      child: Column(
        children: [
          Row(
            children: [
              for (final (label, n, ink, _) in cells)
                Expanded(
                  child: Semantics(
                    label: '$label $n',
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        MdRollingText(
                          '$n',
                          key: Key('count:$label'),
                          rollIn: false,
                          style: MdType.titleL.copyWith(
                            color: ink,
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          label,
                          maxLines: 1,
                          style: MdType.caption.copyWith(color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 9),
          MdStackedBar(
            segments: [
              for (final (_, n, _, fill) in cells) (value: n, color: fill),
            ],
          ),
        ],
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.onScan, required this.onAll});

  final VoidCallback onScan;
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: MdButton(
                key: const Key('openScan'),
                label: 'مسح كارت الطالب',
                icon: Icons.qr_code_scanner_rounded,
                expand: true,
                onPressed: onScan,
              ),
            ),
            if (onAll != null) ...[
              const SizedBox(width: 10),
              MdButton(
                key: const Key('markAllPresent'),
                label: 'الكل حاضر',
                kind: MdButtonKind.ghost,
                onPressed: onAll,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.entry,
    required this.hue,
    required this.canMark,
    required this.busy,
    required this.onTap,
  });

  final StudentRow student;
  final AttendanceEntry? entry;
  final Color hue;
  final bool canMark;
  final bool busy;
  final void Function(AttendanceStatus status) onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final current = entry?.row.status;
    final at = current == null ? -1 : kMarkStatuses.indexOf(current);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 10, 8),
      child: Row(
        children: [
          MdAvatar(name: student.name, color: hue, size: 38),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  student.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MdType.bodyStrong.copyWith(color: c.text, height: 1.3),
                ),
                Row(
                  children: [
                    if (entry?.pending ?? false) ...[
                      Icon(
                        Icons.cloud_upload_outlined,
                        size: 14,
                        color: c.textMuted,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        'كود ${student.cardCode}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MdType.caption.copyWith(color: c.textMuted),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (canMark)
            MdToggle(
              index: at < 0 ? null : at,
              onTap: busy ? null : (i) => onTap(kMarkStatuses[i]),
              options: [
                for (final s in kMarkStatuses)
                  MdToggleOption(
                    key: Key('mark:${student.id}:${s.wire}'),
                    icon: statusIcon(s),
                    label: statusLabelAr(s),
                    fill: statusFill(c, s).$1,
                    on: statusFill(c, s).$2,
                  ),
              ],
            )
          else
            MdPill(
              label: current == null ? 'لم يُسجَّل' : statusLabelAr(current),
              tone: current == null ? MdPillTone.neutral : statusTone(current),
            ),
        ],
      ),
    );
  }
}
