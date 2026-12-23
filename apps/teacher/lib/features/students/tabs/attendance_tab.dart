import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../core/day_label.dart';
import '../../../data/repos/attendance_repository.dart';
import '../../attendance/attendance_labels.dart';
import '../student_tabs.dart';

/// The student's attendance history and a quick mark for today. Needs
/// `view_attendance`; the quick mark needs `mark_attendance` (fail closed).
final StudentTab attendanceTab = StudentTab(
  id: 'attendance',
  icon: Icons.fact_check_outlined,
  section: MdSection.attendance,
  title: 'الحضور',
  permission: kViewAttendance,
  builder: (context, ctx) => AttendanceTab(ctx: ctx),
);

class AttendanceTab extends StatefulWidget {
  const AttendanceTab({super.key, required this.ctx});

  final StudentTabContext ctx;

  @override
  State<AttendanceTab> createState() => _AttendanceTabState();
}

class _AttendanceTabState extends State<AttendanceTab> {
  bool _busy = false;

  Future<void> _markToday(AttendanceAccess a, AttendanceStatus status) async {
    final gid = widget.ctx.student.groupId;
    if (gid == null || _busy) return;
    setState(() => _busy = true);
    try {
      await a.mark(
        studentId: widget.ctx.student.id,
        groupId: gid,
        date: await a.today(),
        status: status,
      );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('تعذّر الحفظ. حاول مرة أخرى.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.ctx.attendance;
    if (!context.can(kViewAttendance)) return const SizedBox.shrink();
    if (a == null) {
      return const Center(child: Text('الخدمة غير متاحة الآن.'));
    }
    final c = MdColors.of(context);
    final canMark = context.can(kMarkAttendance);
    return StreamBuilder<List<AttendanceEntry>>(
      stream: a.watchStudent(widget.ctx.student.id),
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(child: MdEmptyState(title: 'تعذّر تحميل الحضور'));
        }
        final list = snap.data;
        if (list == null) {
          return const Center(child: CircularProgressIndicator());
        }
        int count(AttendanceStatus s) =>
            list.where((e) => e.row.status == s).length;
        return ListView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          children: [
            Row(
              children: [
                for (final s in kMarkStatuses)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: MdSpace.s2,
                      ),
                      child: MdStatCard(
                        key: Key('count:${s.wire}'),
                        caption: statusLabelAr(s),
                        value: '${count(s)}',
                      ),
                    ),
                  ),
              ],
            ),
            if (canMark && widget.ctx.student.groupId != null) ...[
              const SizedBox(height: MdSpace.s4),
              Text(
                'تسجيل اليوم',
                style: MdType.caption.copyWith(color: c.textMuted),
              ),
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
                          key: Key('today:${s.wire}'),
                          label: statusLabelAr(s),
                          kind: MdButtonKind.ghost,
                          onPressed: _busy ? null : () => _markToday(a, s),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: MdSpace.s4),
            if (list.isEmpty)
              const MdEmptyState(title: 'لا يوجد حضور مسجّل بعد'),
            MdListGroup(
              children: [
                for (final e in list)
                  MdListRow(
                    title: dayLabelAr(e.row.date),
                    trailing: MdPill(
                      label: statusLabelAr(e.row.status),
                      tone: statusTone(e.row.status),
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
