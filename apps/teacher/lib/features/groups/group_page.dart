import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../core/quick_tiles.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/students_repository.dart';
import '../attendance/attendance_routes.dart';
import '../classes/group_classes.dart';
import '../money/money_routes.dart';
import '../money/receipt_share.dart' show LinkLauncher;
import '../whatsapp/whatsapp_routes.dart';
import 'group_labels.dart';

/// One group: when it meets, what a teacher does with it (each one tap away), and its students. Needs `view_groups`; every
/// action needs its own permission.
class GroupPage extends StatelessWidget {
  const GroupPage({
    super.key,
    required this.groups,
    required this.groupId,
    this.students,
    this.classes,
    this.bank,
    this.launch,
  });

  final GroupsAccess groups;
  final StudentsAccess? students;

  /// Its classes one by one; the page has no part about them without it.
  final ClassesAccess? classes;
  final QuestionBankAccess? bank;
  final LinkLauncher? launch;
  final String groupId;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<GroupEntry>>(
    stream: groups.watchAll(),
    builder: (context, snap) {
      final hit = (snap.data ?? const <GroupEntry>[]).where(
        (e) => e.group.id == groupId,
      );
      final g = hit.isEmpty ? null : hit.first.group;
      final hue = g == null ? MdAccent.cyan : groupAccent(g.color, g.id);
      return Scaffold(
        appBar: MdAppBar(
          title: g?.name ?? 'المجموعة',
          color: hue.color,
          on: hue.on,
          actions: [
            if (g != null && context.can(kEditGroups))
              Padding(
                padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
                child: MdHeaderButton(
                  key: const Key('editGroup'),
                  tooltip: 'تعديل المجموعة',
                  icon: Icons.edit_outlined,
                  onTap: () => context.push('/groups/${g.id}/edit'),
                ),
              ),
          ],
        ),
        body: PermissionGate(
          perm: kViewGroups,
          child: g != null
              ? _body(context, g, hue)
              : snap.hasData || snap.hasError
              ? const Center(child: MdEmptyState(title: 'المجموعة مش موجودة'))
              : const Center(child: CircularProgressIndicator()),
        ),
      );
    },
  );

  Widget _body(BuildContext context, GroupRow g, MdAccent hue) {
    final perSession = g.billingMode == BillingMode.perSession;
    final price = perSession ? g.pricePerSession : g.pricePerMonth;
    final actions = <QuickAction>[
      if (context.can('view_attendance'))
        (
          key: const Key('groupAttendance'),
          label: 'الحضور',
          icon: Icons.fact_check_outlined,
          section: MdSection.attendance,
          onTap: () => context.push(attendanceRouteFor(g.id)),
        ),
      if (context.can('view_homework'))
        (
          key: const Key('groupHomework'),
          label: 'الواجب',
          icon: Icons.assignment_outlined,
          section: MdSection.homework,
          onTap: () => context.push('/more/homework?group=${g.id}'),
        ),
      if (context.can(kWhatsAppPermission))
        (
          key: const Key('groupMessage'),
          label: 'رسالة',
          icon: Icons.chat_outlined,
          section: MdSection.message,
          onTap: () => context.push(sendRoute(SendTo.group, groupId: g.id)),
        ),
      if (context.can('edit_invoices'))
        (
          key: const Key('groupExtra'),
          label: 'ملزمة',
          icon: Icons.menu_book_outlined,
          section: MdSection.money,
          onTap: () => context.push(groupExtraRoute(g.id)),
        ),
      if (context.can(kEditStudents))
        (
          key: const Key('groupAddStudent'),
          label: 'طالب جديد',
          icon: Icons.person_add_alt_1_outlined,
          section: MdSection.people,
          onTap: () => context.push('/students/new?group=${g.id}'),
        ),
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          color: hue.color,
          on: hue.on,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                g.schedule.isEmpty
                    ? 'من غير مواعيد'
                    : scheduleSummary(g.schedule),
                style: MdType.titleL.copyWith(color: hue.on),
              ),
              Text(
                [
                  EgyptDefaults.gradeSpoken(g.gradeYear),
                  if (price != null && price.piastres > 0)
                    '${price.display()} ${EgyptDefaults.currencyLabel} ${perSession ? 'للحصة' : 'في الشهر'}',
                ].join('، '),
                style: MdType.bodyL.copyWith(color: hue.on),
              ),
            ],
          ),
        ),
        QuickTiles(actions),
        if (classes != null && g.status == GroupStatus.active)
          GroupClasses(
            key: ValueKey('classes:${g.id}'),
            classes: classes!,
            groups: groups,
            group: g,
            bank: bank,
            launch: launch,
          ),
        if (students != null && context.can('view_students'))
          _Students(students: students!, group: g, hue: hue.color),
      ],
    );
  }
}

class _Students extends StatefulWidget {
  const _Students({
    required this.students,
    required this.group,
    required this.hue,
  });

  final StudentsAccess students;
  final GroupRow group;
  final Color hue;

  @override
  State<_Students> createState() => _StudentsState();
}

class _StudentsState extends State<_Students> {
  late Stream<List<StudentEntry>> _stream = widget.students.watch(
    groupId: widget.group.id,
  );

  /// Those who stopped coming are kept apart, folded: the group is who comes to it.
  bool _showLeft = false;

  @override
  void didUpdateWidget(_Students old) {
    super.didUpdateWidget(old);
    if (old.group.id != widget.group.id || old.students != widget.students) {
      _stream = widget.students.watch(groupId: widget.group.id);
    }
  }

  Widget _row(StudentEntry e) => MdListRow(
    key: Key('student:${e.student.id}'),
    title: e.student.name,
    subtitle: e.student.parentPhone ?? e.student.phone,
    leading: MdAvatar(name: e.student.name, color: widget.hue, size: 44),
    onTap: () => context.push('/students/${e.student.id}'),
  );

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final canEdit = context.can(kEditStudents);
    final limit = widget.group.maxStudents;
    return StreamBuilder<List<StudentEntry>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data;
        if (all == null) return const SizedBox.shrink();
        final list = [
          for (final e in all)
            if (e.student.status == StudentStatus.active) e,
        ];
        final left = [
          for (final e in all)
            if (e.student.status != StudentStatus.active) e,
        ];
        return Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: MdSpace.s4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: MdSpace.s2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'الطلاب (${placesAr(list.length, limit)})',
                          style: MdType.titleL.copyWith(color: c.text),
                        ),
                        if (isFull(list.length, limit))
                          const MdPill(label: 'مكتملة', tone: MdPillTone.info),
                      ],
                    ),
                  ),
                  if (canEdit)
                    TextButton(
                      key: const Key('groupImport'),
                      onPressed: () => context.push(
                        '/students/import?group=${widget.group.id}',
                      ),
                      child: const Text('إضافة قايمة'),
                    ),
                ],
              ),
              const SizedBox(height: MdSpace.s2),
              if (list.isEmpty)
                MdCard(
                  child: Text(
                    'لسه مفيش طلاب في المجموعة.',
                    style: MdType.body.copyWith(color: c.textMuted),
                  ),
                )
              else
                MdListGroup(children: [for (final e in list) _row(e)]),
              if (left.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s2),
                TextButton.icon(
                  key: const Key('showLeft'),
                  onPressed: () => setState(() => _showLeft = !_showLeft),
                  icon: Icon(
                    _showLeft
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                  label: Text('متوقفين (${left.length})'),
                ),
                if (_showLeft)
                  MdListGroup(children: [for (final e in left) _row(e)]),
              ],
            ],
          ),
        );
      },
    );
  }
}
