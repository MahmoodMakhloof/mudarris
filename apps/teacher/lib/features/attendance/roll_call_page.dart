import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_log.dart';
import '../money/receipt_share.dart' show LinkLauncher;
import '../sessions/session_board.dart';
import '../sessions/state_counts.dart';
import '../whatsapp/whatsapp_routes.dart';
import 'attendance_labels.dart';
import 'attendance_routes.dart';
import 'host_group.dart';

/// Roll call for one group and day. Viewing needs `view_attendance`; the buttons,
/// mark-all and the door scanner need `mark_attendance` (fail closed).
class RollCallPage extends StatefulWidget {
  const RollCallPage({
    super.key,
    required this.attendance,
    required this.students,
    required this.groups,
    this.classes,
    this.bank,
    this.initialDate,
    this.initialGroupId,
    this.launch,
  });

  final AttendanceAccess attendance;
  final StudentsAccess students;
  final GroupsAccess groups;

  /// What classes were about; without it the page only marks.
  final ClassesAccess? classes;
  final QuestionBankAccess? bank;
  final LinkLauncher? launch;

  /// `YYYY-MM-DD`; the tenant's today when null.
  final String? initialDate;

  /// The group to open on.
  final String? initialGroupId;

  @override
  State<RollCallPage> createState() => _RollCallPageState();
}

/// A longer group gets a search box.
const _searchFrom = 12;

class _RollCallPageState
    extends SessionBoardState<RollCallPage, AttendanceEntry> {
  String _query = '';

  /// Who came to another group's class in place of this one: nobody waits for them here.
  Map<String, AttendanceRow> _madeUp = const {};
  StreamSubscription<Map<String, AttendanceRow>>? _madeUpSub;

  @override
  void boardOpened(String groupId, String date) {
    _madeUpSub?.cancel();
    _madeUp = const {};
    _madeUpSub = widget.attendance.watchMadeUp(groupId, date).listen((m) {
      if (mounted) setState(() => _madeUp = m);
    });
  }

  @override
  void dispose() {
    _madeUpSub?.cancel();
    super.dispose();
  }

  /// Somebody of another group sits with this one today.
  Future<void> _addGuest([String query = '']) async {
    final g = group, d = date;
    if (g == null || d == null || !dateOk()) return;
    final s = await pickGuest(
      context,
      students: widget.students,
      group: g,
      groups: everyGroup,
      except: marks.keys.toSet(),
      query: query,
    );
    if (s == null || !mounted) return;
    know(s);
    await run(
      () => widget.attendance.mark(
        studentId: s.id,
        groupId: g.id,
        date: d,
        status: AttendanceStatus.present,
      ),
    );
  }

  /// Not marked, and not somebody who came to the same class with others.
  bool _waitsFor(StudentRow s) =>
      !marks.containsKey(s.id) && !_madeUp.containsKey(s.id);

  /// What is written under a name: the code, or why the row is not as the others.
  String? _noteOf(StudentRow s) {
    final other = marks.containsKey(s.id) ? null : _madeUp[s.id];
    return other == null
        ? null
        : 'حضر ${weekdayAr(other.date)} مع ${everyGroup[other.groupId]?.name ?? 'مجموعة تانية'}';
  }

  @override
  GroupsAccess get groupsAccess => widget.groups;
  @override
  StudentsAccess get studentsAccess => widget.students;
  @override
  ClassesAccess? get classesAccess => widget.classes;
  @override
  QuestionBankAccess? get bankAccess => widget.bank;
  @override
  LinkLauncher? get launcher => widget.launch;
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

  /// Everyone not marked yet, in one tap: the rest came, or the rest did not.
  Future<void> _markRest(AttendanceStatus status) async {
    final g = groupId!, d = date!;
    final done = <String>[];
    await run(() async {
      for (final s in [...roster]) {
        if (!_waitsFor(s)) continue;
        await widget.attendance.mark(
          studentId: s.id,
          groupId: g,
          date: d,
          status: status,
        );
        done.add(s.id);
      }
    });
    if (done.isEmpty || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        mdActionSnackBar(
          key: const Key('restDone'),
          above: kBoardActionsHeight,
          message: status == AttendanceStatus.present
              ? 'اتسجّل حضور ${done.length}'
              : 'اتسجّل غياب ${done.length}',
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
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف الحضور.',
        ),
      );
    }
    final c = MdColors.of(context);
    final canMark = context.can(kMarkAttendance);
    final canLog = widget.classes != null && context.can(kLogClass);
    final g = group;
    final hue = g == null ? MdAccent.cyan : groupAccent(g.color, g.id);
    final missing = roster.where(_waitsFor).length;
    int marked(AttendanceStatus status) =>
        roster.where((s) => marks[s.id]?.row.status == status).length;
    final absent = marked(AttendanceStatus.absent);
    final shown = [
      for (final s in roster)
        if (studentMatches(s, _query)) s,
    ];
    final outside = this.outside;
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
              : StateCounts(raised: true, [
                  for (final s in kMarkStatuses)
                    (
                      key: Key('count:${statusLabelAr(s)}'),
                      label: statusLabelAr(s),
                      icon: statusIcon(s),
                      n: marked(s),
                      ink: statusInk(c, s),
                      fill: statusFill(c, s).$1,
                    ),
                  (
                    key: const Key('count:لم يُسجَّل'),
                    label: 'لسه',
                    icon: null,
                    n: missing,
                    ink: c.text,
                    fill: c.idle,
                  ),
                ]),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsetsDirectional.only(top: 14, bottom: 16),
            children: [
              if (groups.isEmpty)
                const MdEmptyState(
                  icon: Icons.layers_outlined,
                  title: 'مفيش مجموعات',
                  body: 'ضيف مجموعة الأول عشان تسجّل الحضور.',
                )
              else ...[
                if (dateError != null) buildDateError(context),
                if (groups.length > 1) ...[
                  buildGroupChips(),
                  const SizedBox(height: MdSpace.s3),
                ],
                if (classGone) buildClassNotice(context),
                if (roster.isEmpty)
                  const MdEmptyState(
                    icon: Icons.people_outline_rounded,
                    title: 'المجموعة لسه من غير طلاب',
                    body: 'ضيف طلاب للمجموعة الأول.',
                  )
                else ...[
                  // For who came without the card, in a group too long to look through.
                  if (roster.length > _searchFrom)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        MdSpace.s4,
                        0,
                        MdSpace.s4,
                        MdSpace.s3,
                      ),
                      child: MdSearchField(
                        key: const Key('rollSearch'),
                        hint: 'الاسم أو الموبايل أو الكود',
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                  if (shown.isEmpty)
                    MdEmptyState(
                      icon: Icons.search_off_rounded,
                      title: 'مفيش طالب بالاسم ده في المجموعة',
                      action: canMark
                          ? MdButton(
                              key: const Key('searchAll'),
                              label: 'دوّر في المجموعات التانية',
                              dense: true,
                              onPressed: () => _addGuest(_query.trim()),
                            )
                          : null,
                    )
                  else
                    Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: MdSpace.s4,
                      ),
                      child: MdListGroup(
                        children: [
                          for (final s in shown)
                            _StudentRow(
                              student: s,
                              entry: marks[s.id],
                              note: _noteOf(s),
                              hue: hue.color,
                              canMark: canMark,
                              busy: busy,
                              onTap: (status) => _toggle(s, status),
                            ),
                        ],
                      ),
                    ),
                  // Whoever came from another group, and the way to mark him.
                  if (outside.isNotEmpty || canMark)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        MdSpace.s4,
                        MdSpace.s3,
                        MdSpace.s4,
                        0,
                      ),
                      child: MdListGroup(
                        key: const Key('guests'),
                        children: [
                          for (final s in outside)
                            _StudentRow(
                              student: s,
                              entry: marks[s.id],
                              note: fromAr(s),
                              hue: groupAccent(
                                everyGroup[s.groupId]?.color,
                                s.groupId ?? s.id,
                              ).color,
                              canMark: canMark,
                              busy: busy,
                              onTap: (status) => _toggle(s, status),
                            ),
                          if (canMark)
                            MdListRow(
                              key: const Key('addGuest'),
                              title: 'جه حد من مجموعة تانية؟',
                              subtitle: 'سجّله معاهم هنا',
                              leading: Icon(
                                Icons.person_add_alt_1_outlined,
                                color: c.primary,
                              ),
                              onTap: busy ? null : _addGuest,
                            ),
                        ],
                      ),
                    ),
                  // After the marks, where the teacher is when the class is over.
                  if (g != null && widget.classes != null)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        14,
                        16,
                        0,
                      ),
                      child: ClassLogCard(
                        key: const Key('classLog'),
                        day: classDay?.row,
                        pending: classDay?.pending ?? false,
                        onWrite: canLog ? writeLog : null,
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
        if (canMark && groups.isNotEmpty)
          _Actions(
            onScan: () => context.push(
              '$kAttendanceScanRoute${groupId == null ? '' : '?group=$groupId'}',
            ),
            rest: missing == 0 ? null : (busy ? (_) {} : _markRest),
            some: missing < roster.length,
            // Whoever marks the ones who came leaves out the absent, and the other way round.
            restCame: marked(AttendanceStatus.present) == 0,
            onLog: canLog && missing == 0 && roster.isNotEmpty && logEmpty
                ? writeLog
                : null,
            absent: absent,
            onTell:
                absent == 0 || missing > 0 || !context.can(kWhatsAppPermission)
                ? null
                : () => context.push(
                    sendRoute(SendTo.absent, groupId: groupId, date: date),
                  ),
          ),
      ],
    );
  }
}

/// Marking until everyone is marked, then writing to the parents of the absent.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.onScan,
    required this.rest,
    required this.some,
    required this.restCame,
    required this.onLog,
    required this.absent,
    required this.onTell,
  });

  final VoidCallback onScan;

  /// Marks everyone left; null when nobody is.
  final void Function(AttendanceStatus status)? rest;

  /// Some are marked already: the buttons are about the rest.
  final bool some;

  /// The rest are likely the ones who came, so that button leads.
  final bool restCame;

  /// Writes what the class was about; null while somebody is not marked, and once it is written.
  final VoidCallback? onLog;
  final int absent;
  final VoidCallback? onTell;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final rest = this.rest;
    final tell = onTell;
    final log = onLog;
    final scan = IconButton(
      key: const Key('openScan'),
      tooltip: 'مسح الكارت',
      iconSize: 28,
      color: c.primary,
      onPressed: onScan,
      icon: const Icon(Icons.qr_code_scanner_rounded),
    );
    Widget restButton(AttendanceStatus status, {required bool lead}) {
      final came = status == AttendanceStatus.present;
      return Expanded(
        child: MdButton(
          key: Key(came ? 'restPresent' : 'restAbsent'),
          label: came ? 'الباقي حاضر' : 'الباقي غايب',
          kind: lead ? MdButtonKind.primary : MdButtonKind.ghost,
          expand: true,
          onPressed: () => rest!(status),
        ),
      );
    }

    final List<Widget> buttons;
    if (tell != null) {
      buttons = [
        Expanded(
          child: MdButton(
            key: const Key('tellAbsent'),
            label: 'بلّغ أهل الغايبين ($absent)',
            icon: Icons.chat_outlined,
            expand: true,
            onPressed: tell,
          ),
        ),
        if (log != null)
          IconButton(
            key: const Key('openLog'),
            tooltip: 'الشرح والواجب',
            iconSize: 28,
            color: c.primary,
            onPressed: log,
            icon: const Icon(Icons.menu_book_outlined),
          ),
      ];
    } else if (log != null) {
      buttons = [
        Expanded(
          child: MdButton(
            key: const Key('openLog'),
            label: 'اتشرح إيه؟ والواجب إيه؟',
            icon: Icons.menu_book_outlined,
            expand: true,
            onPressed: log,
          ),
        ),
        scan,
      ];
    } else if (rest != null && some) {
      buttons = [
        restButton(AttendanceStatus.absent, lead: !restCame),
        restButton(AttendanceStatus.present, lead: restCame),
        scan,
      ];
    } else {
      buttons = [
        Expanded(
          child: MdButton(
            key: const Key('openScan'),
            label: 'مسح الكارت',
            icon: Icons.qr_code_scanner_rounded,
            expand: true,
            onPressed: onScan,
          ),
        ),
        if (rest != null)
          MdButton(
            key: const Key('restPresent'),
            label: 'الكل حاضر',
            kind: MdButtonKind.ghost,
            onPressed: () => rest(AttendanceStatus.present),
          ),
      ];
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
        child: Row(spacing: 10, children: buttons),
      ),
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.entry,
    required this.note,
    required this.hue,
    required this.canMark,
    required this.busy,
    required this.onTap,
  });

  final StudentRow student;
  final AttendanceEntry? entry;

  /// Said in place of the card code.
  final String? note;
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
          MdAvatar(name: student.name, color: hue, size: 40),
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
                        note ?? 'كود ${student.cardCode}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MdType.caption.copyWith(
                          color: note == null ? c.textMuted : c.text,
                        ),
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
              label: current == null ? 'لسه' : statusLabelAr(current),
              tone: current == null ? MdPillTone.neutral : statusTone(current),
            ),
        ],
      ),
    );
  }
}
