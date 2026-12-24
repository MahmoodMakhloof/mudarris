import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/students_repository.dart';
import '../settings/notifications_settings_page.dart' show kNotificationsRoute;
import '../settings/settings_widgets.dart' show kManageSettings;
import 'send_round.dart';
import 'whatsapp_routes.dart';

/// المزيد > رسائل واتساب: who does the teacher want to write to? Each line opens a round of messages; the texts are at the
/// end. A line needs its own permission.
class SendCenterPage extends StatefulWidget {
  const SendCenterPage({
    super.key,
    required this.students,
    required this.groups,
    this.attendance,
    this.homework,
    this.money,
    this.accessCodes,
  });

  final StudentsAccess students;
  final GroupsAccess groups;
  final AttendanceAccess? attendance;
  final HomeworkAccess? homework;
  final MoneyAccess? money;
  final AccessCodesAccess? accessCodes;

  @override
  State<SendCenterPage> createState() => _SendCenterPageState();
}

class _SendCenterPageState extends State<SendCenterPage> {
  int? _absent;
  int? _missedHomework;
  int? _owing;

  /// Null while guardians are not asked for their consent (or it is not known): then there is no line about it.
  int? _noConsent;

  @override
  void initState() {
    super.initState();
    _count();
  }

  /// The counts are a help, not a gate: a failure just leaves them out.
  Future<void> _count() async {
    final attendance = widget.attendance;
    final homework = widget.homework;
    final money = widget.money;
    try {
      if (attendance != null) {
        final list = await absentStudents(
          attendance: attendance,
          students: widget.students,
          groups: widget.groups,
          date: await attendance.today(),
        );
        if (mounted) setState(() => _absent = list.length);
      }
      if (homework != null) {
        final list = await homeworkMissers(
          homework: homework,
          students: widget.students,
          groups: widget.groups,
          date: await homework.today(),
        );
        if (mounted) setState(() => _missedHomework = list.length);
      }
      if (money != null) {
        final owing = await owingByStudent(money);
        if (mounted) setState(() => _owing = owing.length);
      }
    } on Object {
      // Without a count the line still opens.
    }
    if (!mounted || !context.canNow(SendTo.consent.perm)) return;
    try {
      final c = await widget.accessCodes?.missingConsents();
      if (mounted && c != null) {
        setState(() => _noConsent = c.asked ? c.studentIds.length : null);
      }
    } on Object {
      // Online only; the line comes with the next visit.
    }
  }

  Future<void> _open(SendTo to) async {
    await context.push<void>(sendRoute(to));
    if (mounted) await _count();
  }

  @override
  Widget build(BuildContext context) => PermissionGate(
    perm: kWhatsAppPermission,
    child: Builder(
      builder: (context) {
        MdListRow line(
          SendTo to,
          String title,
          String note,
          IconData icon,
          MdSection section, [
          int? count,
        ]) => MdListRow(
          key: Key('send:${to.name}'),
          title: title,
          subtitle: note,
          leading: MdIconTile(icon, section: section),
          trailing: count == null
              ? const Icon(Icons.chevron_right_rounded, size: 22)
              : MdPill(
                  label: '$count',
                  tone: count == 0 ? MdPillTone.neutral : MdPillTone.warn,
                ),
          onTap: () => _open(to),
        );
        final lines = [
          if (context.can(SendTo.absent.perm))
            line(
              SendTo.absent,
              'أهالي الغايبين النهارده',
              'إشعار غياب جاهز',
              Icons.person_off_outlined,
              MdSection.attendance,
              _absent,
            ),
          if (widget.homework != null && context.can(SendTo.homework.perm))
            line(
              SendTo.homework,
              'اللي ماعملوش واجب النهارده',
              'رسالة فيها الواجب المطلوب',
              Icons.assignment_late_outlined,
              MdSection.homework,
              _missedHomework,
            ),
          if (context.can(SendTo.owing.perm))
            line(
              SendTo.owing,
              'اللي عليهم فلوس',
              'تذكير بالمبلغ والشهر',
              Icons.payments_outlined,
              MdSection.money,
              _owing,
            ),
          if (context.can(SendTo.group.perm))
            line(
              SendTo.group,
              'مجموعة كاملة',
              'ميعاد اتغيّر، امتحان، أي حاجة',
              Icons.layers_outlined,
              MdSection.people,
            ),
          if (_noConsent != null)
            line(
              SendTo.consent,
              'موافقة ولي الأمر',
              'اللي لسه ما وافقوش',
              Icons.verified_user_outlined,
              MdSection.people,
              _noConsent,
            ),
          if (context.can(SendTo.report.perm))
            line(
              SendTo.report,
              'تقرير الشهر',
              'حضور وواجب ودرجات',
              Icons.assignment_outlined,
              MdSection.exam,
            ),
          if (context.can(SendTo.codes.perm))
            line(
              SendTo.codes,
              'أكواد متابعة ولي الأمر',
              'عشان يفتحوا تطبيق العائلة',
              Icons.qr_code_rounded,
              MdSection.message,
            ),
        ];
        return ListView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          children: [
            if (lines.isNotEmpty) MdListGroup(children: lines),
            const SizedBox(height: MdSpace.s4),
            MdListGroup(
              children: [
                MdListRow(
                  key: const Key('openTemplates'),
                  title: 'نصوص الرسائل',
                  subtitle: 'عدّل كلام الرسالة',
                  leading: const MdIconTile(Icons.edit_note_rounded),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 22),
                  onTap: () => context.push<void>(kWhatsAppTemplatesRoute),
                ),
                if (context.can(kManageSettings))
                  MdListRow(
                    key: const Key('openAutomatic'),
                    title: 'إشعارات بتروح لوحدها',
                    subtitle: 'تذكير المصروفات وملخص اليوم، في تطبيق العائلة',
                    leading: const MdIconTile(
                      Icons.notifications_active_outlined,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 22),
                    onTap: () => context.push<void>(kNotificationsRoute),
                  ),
              ],
            ),
          ],
        );
      },
    ),
  );
}
