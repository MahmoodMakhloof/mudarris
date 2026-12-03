import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../whatsapp/send_sheet.dart';
import '../whatsapp/templates_repository.dart';
import 'student_tabs.dart';

/// The tab host of one student. It shows the tabs of [tabs] the user may see
/// (each tab's `permission`; fails closed) and owns edit and delete.
class StudentDetailPage extends StatefulWidget {
  const StudentDetailPage({
    super.key,
    required this.students,
    required this.studentId,
    required this.tabs,
    this.groups,
    this.attendance,
    this.homework,
    this.money,
    this.examResults,
    this.exams,
    this.accessCodes,
    this.profile,
    this.launch,
  });

  final StudentsAccess students;
  final String studentId;
  final List<StudentTab> tabs;
  final GroupsAccess? groups;
  final AttendanceAccess? attendance;
  final HomeworkAccess? homework;
  final MoneyAccess? money;
  final ExamResultsAccess? examResults;
  final ExamsAccess? exams;
  final AccessCodesAccess? accessCodes;

  /// Supplies the teacher's title for the WhatsApp message.
  final ProfileAccess? profile;
  final Future<bool> Function(Uri uri)? launch;

  @override
  State<StudentDetailPage> createState() => _StudentDetailPageState();
}

class _StudentDetailPageState extends State<StudentDetailPage> {
  TeacherCopy? _copy;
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

  Future<void> _delete(StudentRow s) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'حذف الطالب؟',
          body: 'سيتم حذف «${s.name}» وتعطيل أكواد العائلة الخاصة به.',
          actions: [
            MdButton(
              label: 'إلغاء',
              kind: MdButtonKind.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            MdButton(
              key: const Key('confirmDelete'),
              label: 'حذف',
              kind: MdButtonKind.danger,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.students.delete(s.id);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('تعذّر الحذف. حاول مرة أخرى.')),
        );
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
    final visible = [
      for (final t in widget.tabs)
        if (context.can(t.permission)) t,
    ];
    return StreamBuilder<StudentEntry?>(
      stream: canView ? _stream : null,
      builder: (context, snap) {
        final entry = snap.data;
        final s = entry?.student;
        return Scaffold(
          appBar: AppBar(
            title: Text(s?.name ?? 'الطالب'),
            actions: [
              if (s != null && context.can(kSendWhatsapp))
                IconButton(
                  key: const Key('whatsappStudent'),
                  tooltip: 'رسالة واتساب',
                  icon: const Icon(Icons.chat_outlined),
                  onPressed: () => showSendSheet(
                    context,
                    canSend: true,
                    studentId: s.id,
                    send: const SendContext(kind: TemplateKind.absence),
                    launch: widget.launch,
                  ),
                ),
              if (s != null && canEdit)
                IconButton(
                  key: const Key('editStudent'),
                  tooltip: 'تعديل',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => context.push('/students/${s.id}/edit'),
                ),
              if (s != null && canDelete)
                IconButton(
                  key: const Key('deleteStudent'),
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(s),
                ),
            ],
          ),
          body: !canView || visible.isEmpty
              ? const Center(
                  child: MdEmptyState(
                    title: 'غير متاح',
                    body: 'ليس لديك صلاحية عرض بيانات الطالب.',
                  ),
                )
              : snap.hasError
              ? const Center(
                  child: MdEmptyState(title: 'تعذّر تحميل بيانات الطالب'),
                )
              : snap.connectionState == ConnectionState.waiting &&
                    snap.data == null
              ? const Center(child: CircularProgressIndicator())
              : s == null
              ? const Center(child: MdEmptyState(title: 'الطالب غير موجود'))
              : _Tabs(
                  key: ValueKey(visible.map((t) => t.id).join(',')),
                  tabs: visible,
                  ctx: StudentTabContext(
                    student: s,
                    students: widget.students,
                    groups: widget.groups,
                    attendance: widget.attendance,
                    homework: widget.homework,
                    money: widget.money,
                    examResults: widget.examResults,
                    exams: widget.exams,
                    accessCodes: widget.accessCodes,
                    copy: _copy,
                    launch: widget.launch,
                  ),
                ),
        );
      },
    );
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({super.key, required this.tabs, required this.ctx});

  final List<StudentTab> tabs;
  final StudentTabContext ctx;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: tabs.length,
    child: Column(
      children: [
        if (tabs.length > 1)
          TabBar(
            isScrollable: true,
            tabs: [for (final t in tabs) Tab(text: t.title)],
          ),
        Expanded(
          child: TabBarView(
            children: [for (final t in tabs) t.builder(context, ctx)],
          ),
        ),
      ],
    ),
  );
}
