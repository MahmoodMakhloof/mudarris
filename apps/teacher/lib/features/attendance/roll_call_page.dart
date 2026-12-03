import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/students_repository.dart';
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

class _RollCallPageState extends State<RollCallPage>
    with WidgetsBindingObserver {
  List<GroupRow> _groups = const [];
  String? _groupId;
  String? _today;
  String? _date;
  List<StudentRow> _roster = const [];
  Map<String, AttendanceEntry> _marks = const {};
  String? _dateError;

  /// The shown day is the tenant's today until the teacher steps to another.
  bool _followToday = true;
  bool _busy = false;

  StreamSubscription<List<GroupEntry>>? _groupsSub;
  StreamSubscription<List<StudentEntry>>? _rosterSub;
  StreamSubscription<List<AttendanceEntry>>? _marksSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _followToday = widget.initialDate == null;
    _date = widget.initialDate;
    _groupsSub = widget.groups.watchAll().listen((list) {
      final active = [
        for (final e in list)
          if (e.group.status == GroupStatus.active) e.group,
      ];
      if (!mounted) return;
      setState(() => _groups = active);
      if (_groupId == null || !active.any((g) => g.id == _groupId)) {
        if (active.isNotEmpty) _selectGroup(active.first.id);
      }
    });
    widget.attendance.today().then((t) {
      if (!mounted) return;
      setState(() => _today = t);
      if (_date == null) {
        _date = t;
        _watchMarks();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _groupsSub?.cancel();
    _rosterSub?.cancel();
    _marksSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshToday();
  }

  /// Re-reads the tenant's today (midnight can pass while the page is open); a
  /// page showing "today" moves to the new day.
  Future<void> _refreshToday() async {
    final String t;
    try {
      t = await widget.attendance.today();
    } on Object {
      return;
    }
    if (!mounted || t == _today) return;
    setState(() {
      _today = t;
      if (_followToday) {
        _date = t;
        _marks = const {};
        _dateError = null;
      }
    });
    if (_followToday) _watchMarks();
  }

  void _selectGroup(String id) {
    setState(() {
      _groupId = id;
      _roster = const [];
      _marks = const {};
    });
    _rosterSub?.cancel();
    _rosterSub = widget.students
        .watch(groupId: id, status: StudentStatus.active)
        .listen((list) {
          if (mounted) {
            setState(() => _roster = [for (final e in list) e.student]);
          }
        });
    _watchMarks();
  }

  void _watchMarks() {
    _marksSub?.cancel();
    final g = _groupId;
    final d = _date;
    if (g == null || d == null) return;
    _marksSub = widget.attendance.watchSession(g, d).listen((list) {
      if (mounted) {
        setState(() => _marks = {for (final e in list) e.row.studentId: e});
      }
    });
  }

  bool get _beyondTomorrow {
    final t = _today;
    final d = _date;
    return t != null && d != null && d.compareTo(addDays(t, 1)) > 0;
  }

  void _step(int days) {
    final d = _date;
    final t = _today;
    if (d == null || t == null) return;
    final next = addDays(d, days);
    if (next.compareTo(addDays(t, 1)) > 0) {
      setState(() => _dateError = kDateTooFarMessage);
      return;
    }
    setState(() {
      _date = next;
      _followToday = false;
      _dateError = null;
      _marks = const {};
    });
    _watchMarks();
  }

  /// False (with the message shown) when the date is refused; nothing is
  /// enqueued then.
  bool _dateOk() {
    if (_beyondTomorrow) {
      setState(() => _dateError = kDateTooFarMessage);
      return false;
    }
    return true;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _refreshToday();
      if (!_dateOk()) return;
      await action();
    } on AttendanceDateTooFar catch (e) {
      if (mounted) setState(() => _dateError = e.message);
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

  Future<void> _toggle(StudentRow s, AttendanceStatus status) => _run(() async {
    final g = _groupId!;
    final d = _date!;
    if (_marks[s.id]?.row.status == status) {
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

  Future<void> _markAllPresent() => _run(() async {
    for (final s in _roster) {
      if (_marks.containsKey(s.id)) continue;
      await widget.attendance.mark(
        studentId: s.id,
        groupId: _groupId!,
        date: _date!,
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
      for (final s in _roster)
        if (!_marks.containsKey(s.id)) s,
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        if (_groups.isEmpty)
          const MdEmptyState(
            title: 'لا توجد مجموعات',
            body: 'أضف مجموعة أولًا لتسجيل الحضور.',
          )
        else ...[
          Wrap(
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s2,
            children: [
              for (final g in _groups)
                InkWell(
                  key: Key('group:${g.id}'),
                  borderRadius: BorderRadius.circular(MdRadius.lg),
                  onTap: () => _selectGroup(g.id),
                  child: MdPill(
                    label: g.name,
                    tone: g.id == _groupId
                        ? MdPillTone.gold
                        : MdPillTone.neutral,
                  ),
                ),
            ],
          ),
          const SizedBox(height: MdSpace.s3),
          Row(
            children: [
              IconButton(
                key: const Key('prevDay'),
                tooltip: 'اليوم السابق',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _step(-1),
              ),
              Expanded(
                child: Text(
                  _date ?? '',
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              IconButton(
                key: const Key('nextDay'),
                tooltip: 'اليوم التالي',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _step(1),
              ),
            ],
          ),
          if (_dateError != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: Text(
                _dateError!,
                key: const Key('dateError'),
                textAlign: TextAlign.center,
                style: MdType.caption.copyWith(color: c.warn),
              ),
            ),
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
                        'لم يُسجَّل حضور ${missing.length} من ${_roster.length}',
                        style: MdType.body.copyWith(color: c.text),
                      ),
                    ),
                    if (canMark)
                      MdButton(
                        key: const Key('markAllPresent'),
                        label: 'الكل حاضر',
                        kind: MdButtonKind.ghost,
                        onPressed: _busy ? null : _markAllPresent,
                      ),
                  ],
                ),
              ),
            ),
          if (_roster.isEmpty)
            const MdEmptyState(
              title: 'لا يوجد طلاب في المجموعة',
              body: 'أضف طلابًا إلى هذه المجموعة أولًا.',
            ),
          for (final s in _roster)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: _StudentRow(
                student: s,
                entry: _marks[s.id],
                canMark: canMark,
                busy: _busy,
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
