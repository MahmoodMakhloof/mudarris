import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../core/day_label.dart';
import '../../../data/repos/students_repository.dart';
import '../../settings/settings_widgets.dart';
import '../select_sibling_dialog.dart';
import '../student_tabs.dart';

/// The student's own data, card code and siblings.
final StudentTab profileTab = StudentTab(
  id: 'profile',
  icon: Icons.person_outline_rounded,
  section: MdSection.info,
  title: 'البيانات',
  permission: kViewStudents,
  builder: (context, ctx) => ProfileTab(ctx: ctx),
);

String statusLabel(StudentStatus s) => switch (s) {
  StudentStatus.active => 'منتظم',
  StudentStatus.inactive => 'متوقف',
  StudentStatus.suspended => 'موقوف',
  StudentStatus.unknown => 'غير معروف',
};

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key, required this.ctx});

  final StudentTabContext ctx;

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  Future<List<StudentRow>>? _siblings;
  String? _siblingsFor;
  String? _groupName;

  StudentsAccess get _students => widget.ctx.students;
  StudentRow get _s => widget.ctx.student;

  @override
  void initState() {
    super.initState();
    _loadGroup();
  }

  Future<void> _loadGroup() async {
    final gid = _s.groupId;
    final groups = widget.ctx.groups;
    if (gid == null || groups == null) return;
    try {
      final all = await groups.watchAll().first;
      for (final e in all) {
        if (e.group.id == gid && mounted) {
          setState(() => _groupName = e.group.name);
        }
      }
    } on Object {
      // No group name: the row is simply not shown.
    }
  }

  Future<List<StudentRow>> _siblingsFuture() {
    final fam = _s.familyId;
    if (fam == null) return Future.value(const []);
    if (_siblings == null || _siblingsFor != fam) {
      _siblingsFor = fam;
      _siblings = _students.siblings(fam);
    }
    return _siblings!;
  }

  Future<void> _link() async {
    final picked = await showDialog<String>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) =>
          SelectSiblingDialog(students: _students, exclude: _s),
    );
    if (picked == null || !mounted) return;
    try {
      await _students.linkSibling(_s.id, picked);
      if (!mounted) return;
      setState(() => _siblings = null);
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('تم ربط الأخ أو الأخت')));
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('تعذّر الربط. حاول مرة أخرى.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final s = _s;
    Widget row(String label, String? value, {bool ltr = false}) {
      if (value == null || value.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: Text(
                label,
                style: MdType.body.copyWith(color: c.textMuted),
              ),
            ),
            Expanded(
              child: Text(
                value,
                textDirection: ltr ? TextDirection.ltr : null,
                textAlign: ltr ? TextAlign.start : null,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        MdCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'البيانات',
                      style: MdType.titleL.copyWith(color: c.text),
                    ),
                  ),
                  MdPill(
                    label: statusLabel(s.status),
                    tone: s.status == StudentStatus.active
                        ? MdPillTone.ok
                        : MdPillTone.warn,
                  ),
                ],
              ),
              const SizedBox(height: MdSpace.s3),
              row('كود البطاقة', s.cardCode, ltr: true),
              row('الموبايل', s.phone, ltr: true),
              row('ولي الأمر', s.parentName),
              row('موبايل ولي الأمر', s.parentPhone, ltr: true),
              row('المجموعة', _groupName),
              row(
                'تاريخ الانضمام',
                s.joinDate == null ? null : fullDayAr(s.joinDate!),
              ),
              row('ملاحظات', s.notes),
            ],
          ),
        ),
        const SizedBox(height: MdSpace.s4),
        const SectionTitle('الإخوة'),
        const SizedBox(height: MdSpace.s2),
        FutureBuilder<List<StudentRow>>(
          future: _siblingsFuture(),
          builder: (context, snap) {
            final others = [
              for (final x in snap.data ?? const <StudentRow>[])
                if (x.id != s.id) x,
            ];
            if (others.isEmpty) {
              return Text(
                'لا يوجد إخوة مرتبطون.',
                style: MdType.bodyS.copyWith(color: c.textMuted),
              );
            }
            return Column(
              children: [
                for (final x in others)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      bottom: MdSpace.s2,
                    ),
                    child: MdListRow(
                      key: Key('siblingRow:${x.id}'),
                      title: x.name,
                    ),
                  ),
              ],
            );
          },
        ),
        PermissionGate(
          perm: kEditStudents,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
            child: MdButton(
              key: const Key('linkSibling'),
              label: 'ربط أخ أو أخت',
              kind: MdButtonKind.ghost,
              onPressed: _link,
            ),
          ),
        ),
      ],
    );
  }
}
