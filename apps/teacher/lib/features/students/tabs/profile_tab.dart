import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../core/day_label.dart';
import '../../../core/tenant_clock.dart';
import '../../../data/repos/students_repository.dart';
import '../../money/receipt_share.dart' show launchExternal;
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
  StudentStatus.unknown => 'مش معروف',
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
      )?.showSnackBar(const SnackBar(content: Text('اتربطوا ببعض')));
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('متربطوش. جرّب تاني.')));
      }
    }
  }

  Future<void> _call(String phone) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (await (widget.ctx.launch ?? launchExternal)(
        Uri(scheme: 'tel', path: phone),
      )) {
        return;
      }
    } on Object {
      // Said below.
    }
    messenger?.showSnackBar(
      SnackBar(content: Text('المكالمة مافتحتش. الرقم $phone')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final s = _s;
    Widget row(
      String label,
      String? value, {
      bool ltr = false,
      (Key, IconData, String, VoidCallback)? act,
    }) {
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
            if (act case (final key, final icon, final tip, final onPressed))
              SizedBox(
                height: 24,
                child: IconButton(
                  key: key,
                  tooltip: tip,
                  padding: EdgeInsets.zero,
                  icon: Icon(icon, size: 21, color: c.primaryText),
                  onPressed: onPressed,
                ),
              ),
          ],
        ),
      );
    }

    (Key, IconData, String, VoidCallback)? call(String id, String? phone) =>
        phone == null
        ? null
        : (
            Key('call:$id'),
            Icons.call_outlined,
            'اتصال بـ$phone',
            () => _call(phone),
          );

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
              row(
                'كود البطاقة',
                s.cardCode,
                ltr: true,
                act: (
                  const Key('printCard'),
                  Icons.print_outlined,
                  'اطبع بطاقته',
                  () => context.push('/students/print-cards?student=${s.id}'),
                ),
              ),
              row(
                'الموبايل',
                s.phone,
                ltr: true,
                act: call('student', s.phone),
              ),
              row('ولي الأمر', s.parentName),
              row(
                'موبايل ولي الأمر',
                s.parentPhone,
                ltr: true,
                act: call('parent', s.parentPhone),
              ),
              row('المجموعة', _groupName),
              // The day his fees count from: ahead of today for who starts with the next month.
              row(
                s.joinDate != null &&
                        s.joinDate!.compareTo(ymd(phoneClock())) > 0
                    ? 'مصروفاته تبدأ'
                    : 'تاريخ الانضمام',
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
                'مفيش إخوة مربوطين بيه.',
                style: MdType.bodyS.copyWith(color: c.textMuted),
              );
            }
            return MdListGroup(
              children: [
                for (final x in others)
                  MdListRow(
                    key: Key('siblingRow:${x.id}'),
                    title: x.name,
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: c.textMuted,
                    ),
                    onTap: () => context.push('/students/${x.id}'),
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
