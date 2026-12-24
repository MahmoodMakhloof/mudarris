import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../whatsapp/send_round.dart';
import '../whatsapp/send_sheet.dart';
import '../whatsapp/templates_repository.dart';
import 'delete_student_dialog.dart';
import 'student_header.dart';
import 'student_tabs.dart';
import 'tabs/profile_tab.dart' show statusLabel;

/// The tab host of one student. It shows the tabs of [tabs] the user may see
/// (each tab's `permission`; fails closed) and owns edit and delete.
class StudentDetailPage extends StatefulWidget {
  const StudentDetailPage({
    super.key,
    required this.students,
    required this.studentId,
    required this.tabs,
    this.tab,
    this.groups,
    this.attendance,
    this.homework,
    this.money,
    this.examResults,
    this.exams,
    this.accessCodes,
    this.profile,
    this.followUp,
    this.classes,
    this.launch,
  });

  final StudentsAccess students;
  final String studentId;
  final List<StudentTab> tabs;

  /// The id of the tab to open on; the first one when it is null or not his to see.
  final String? tab;
  final GroupsAccess? groups;
  final AttendanceAccess? attendance;
  final HomeworkAccess? homework;
  final MoneyAccess? money;
  final ExamResultsAccess? examResults;
  final ExamsAccess? exams;
  final AccessCodesAccess? accessCodes;

  /// Supplies the teacher's title for the WhatsApp message.
  final ProfileAccess? profile;

  /// The student's month, for a report to the family.
  final FollowUpAccess? followUp;
  final ClassesAccess? classes;
  final Future<bool> Function(Uri uri)? launch;

  @override
  State<StudentDetailPage> createState() => _StudentDetailPageState();
}

class _StudentDetailPageState extends State<StudentDetailPage> {
  TeacherCopy? _copy;
  late final _groups = widget.groups?.watchAll();
  late final Stream<StudentEntry?> _stream = widget.students.watchOne(
    widget.studentId,
  );

  @override
  void initState() {
    super.initState();
    _loadCopy();
  }

  Future<void> _loadCopy() async {
    final p = widget.profile;
    if (p == null) return;
    try {
      final row = await p.watch().firstWhere((r) => r != null);
      if (mounted) setState(() => _copy = TeacherCopy(row!));
    } on Object {
      // No title: the share button is simply not offered.
    }
  }

  /// The message sheet, already filled with what this student owes and their latest result: each only when the user may
  /// see it, so the page passes nothing else.
  Future<void> _message(
    StudentRow s, {
    AttendanceAccess? attendance,
    MoneyAccess? money,
    ExamResultsAccess? results,
  }) async {
    var send = const SendContext(kind: TemplateKind.absence);
    try {
      send = await sendAboutStudent(
        s,
        attendance: attendance,
        money: money,
        results: results,
        exams: widget.exams,
        followUp: widget.followUp,
        classes: widget.classes,
      ).timeout(const Duration(seconds: 3));
    } on Object {
      // The sheet opens anyway; what is missing is typed.
    }
    if (!mounted) return;
    await showSendSheet(
      context,
      canSend: true,
      studentId: s.id,
      send: send,
      launch: widget.launch,
    );
  }

  Future<void> _delete(StudentRow s) async {
    final how = await showDeleteStudent(
      context,
      name: s.name,
      mayErase: context.canNow(kOwnerOnly),
    );
    if (how == null || !mounted) return;
    try {
      await switch (how) {
        StudentRemoval.delete => widget.students.delete(s.id),
        StudentRemoval.erase => widget.students.erase(s.id),
      };
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('متحذفش. جرّب تاني.')));
      }
      return;
    }
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/students');
    }
  }

  @override
  Widget build(BuildContext context) {
    final canView = context.can(kViewStudents);
    final canEdit = context.can(kEditStudents);
    final canDelete = context.can(kDeleteStudents);
    final attendance = context.can('view_attendance')
        ? widget.attendance
        : null;
    final money = context.can('view_invoices') ? widget.money : null;
    final results = context.can('view_results') ? widget.examResults : null;
    final visible = [
      for (final t in widget.tabs)
        if (context.can(t.permission)) t,
    ];
    return StreamBuilder<StudentEntry?>(
      stream: canView ? _stream : null,
      builder: (context, snap) {
        final entry = snap.data;
        final s = entry?.student;
        final Widget? problem = !canView || visible.isEmpty
            ? const MdEmptyState(
                title: 'مش متاح ليك',
                body: 'معندكش صلاحية تشوف بيانات الطالب.',
              )
            : snap.hasError
            ? const MdEmptyState(title: 'مقدرناش نحمّل بيانات الطالب')
            : snap.connectionState == ConnectionState.waiting &&
                  snap.data == null
            ? const CircularProgressIndicator()
            : s == null
            ? const MdEmptyState(title: 'الطالب مش موجود')
            : null;
        if (problem != null) {
          return Scaffold(
            appBar: MdAppBar(
              title: s?.name ?? 'الطالب',
              section: MdSection.people,
            ),
            body: Center(child: problem),
          );
        }
        final ctx = StudentTabContext(
          student: s!,
          students: widget.students,
          groups: widget.groups,
          attendance: widget.attendance,
          homework: widget.homework,
          money: widget.money,
          examResults: widget.examResults,
          exams: widget.exams,
          accessCodes: widget.accessCodes,
          profile: widget.profile,
          copy: _copy,
          launch: widget.launch,
        );
        return StreamBuilder<List<GroupEntry>>(
          stream: _groups,
          builder: (context, groups) {
            GroupRow? group;
            for (final e in groups.data ?? const <GroupEntry>[]) {
              if (e.group.id == s.groupId) group = e.group;
            }
            final hue = group == null
                ? MdAccent.slate
                : groupAccent(group.color, group.id);
            return Scaffold(
              body: _Body(
                key: ValueKey(visible.map((t) => t.id).join(',')),
                tabs: visible,
                first: visible.indexWhere((t) => t.id == widget.tab),
                ctx: ctx,
                color: hue.color,
                header: MdHeader(
                  title: 'الطالب',
                  color: hue.color,
                  on: hue.on,
                  actions: [
                    if (canEdit)
                      MdHeaderButton(
                        key: const Key('editStudent'),
                        tooltip: 'تعديل',
                        icon: Icons.edit_outlined,
                        onTap: () => context.push('/students/${s.id}/edit'),
                      ),
                    if (canDelete)
                      MdHeaderButton(
                        key: const Key('deleteStudent'),
                        tooltip: 'حذف',
                        icon: Icons.delete_outline_rounded,
                        onTap: () => _delete(s),
                      ),
                  ],
                  below: _Who(student: s, group: group, hue: hue),
                ),
                onMessage: context.can(kSendWhatsapp)
                    ? () => _message(
                        s,
                        attendance: attendance,
                        money: money,
                        results: results,
                      )
                    : null,
              ),
            );
          },
        );
      },
    );
  }
}

class _Who extends StatelessWidget {
  const _Who({required this.student, required this.group, required this.hue});

  final StudentRow student;
  final GroupRow? group;
  final MdAccent hue;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      MdAvatar(name: student.name, color: hue.color, size: 60, solid: true),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              student.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MdType.headline.copyWith(color: hue.on, height: 1.3),
            ),
            Text(
              group?.name ?? 'من غير مجموعة',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MdType.body.copyWith(color: hue.on),
            ),
          ],
        ),
      ),
      if (student.status != StudentStatus.active)
        MdPill(label: statusLabel(student.status), tone: MdPillTone.warn),
    ],
  );
}

class _Body extends StatelessWidget {
  const _Body({
    super.key,
    required this.tabs,
    required this.first,
    required this.ctx,
    required this.header,
    required this.color,
    required this.onMessage,
  });

  final List<StudentTab> tabs;

  /// The tab to open on; below zero, the first.
  final int first;
  final StudentTabContext ctx;
  final Widget header;

  /// The header's colour.
  final Color color;
  final VoidCallback? onMessage;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final status = MediaQuery.paddingOf(context).top;
    final pinned = tabs.length > 1;
    return DefaultTabController(
      length: tabs.length,
      initialIndex: first < 0 ? 0 : first,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Stays under the clock and the battery, so nothing scrolls over them.
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: MdHeader.statusBarOn(color),
            child: ColoredBox(
              color: color,
              child: SizedBox(height: status),
            ),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: NestedScrollView(
                headerSliverBuilder: (context, _) => [
                  SliverToBoxAdapter(child: header),
                  SliverToBoxAdapter(
                    child: ColoredBox(
                      color: c.surface,
                      child: StudentSummary(ctx: ctx, onMessage: onMessage),
                    ),
                  ),
                  if (pinned)
                    // The tabs lie over the top of the tab's page, which is moved down by their height below: without this
                    // the page scrolls under them, and another tab opens with its first lines hidden.
                    SliverOverlapAbsorber(
                      handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                        context,
                      ),
                      sliver: SliverPersistentHeader(
                        pinned: true,
                        delegate: _PinnedTabs(
                          color: c.surface,
                          line: c.hairline,
                          child: MdSectionTabs(
                            tabs: [
                              for (final t in tabs)
                                (
                                  label: t.title,
                                  icon: t.icon,
                                  section: t.section,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
                body: Padding(
                  padding: EdgeInsetsDirectional.only(
                    top: pinned ? _PinnedTabs.height : 0,
                  ),
                  child: TabBarView(
                    children: [for (final t in tabs) t.builder(context, ctx)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PinnedTabs extends SliverPersistentHeaderDelegate {
  const _PinnedTabs({
    required this.child,
    required this.color,
    required this.line,
  });

  final Widget child;
  final Color color;
  final Color line;

  static const height = 80.0;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrink, bool overlaps) => Container(
    padding: const EdgeInsetsDirectional.fromSTEB(10, 9, 10, 8),
    decoration: BoxDecoration(
      color: color,
      border: Border(bottom: BorderSide(color: line)),
    ),
    child: child,
  );

  @override
  bool shouldRebuild(_PinnedTabs old) =>
      old.child != child || old.color != color || old.line != line;
}
