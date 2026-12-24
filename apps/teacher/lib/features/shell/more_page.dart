import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/contact.dart';
import '../../app/permission_gate.dart';
import '../../data/repos/registrations_repository.dart';
import '../activity/activity_routes.dart';
import '../followup/follow_up_page.dart' show kFollowUpRoute;
import '../money/money_routes.dart';
import '../question_bank/question_bank_routes.dart';
import '../registrations/registrations_routes.dart';
import '../settings/logout_flow.dart';
import '../settings/settings_widgets.dart';
import '../subscription/subscription_routes.dart';
import '../whatsapp/whatsapp_routes.dart';

/// Where an entry stands on المزيد: a coloured block for what is opened every day or for money, a row for the rest.
enum MorePart { daily, money, manage }

/// One entry under المزيد. [perm] null means everyone sees it.
class MoreEntry {
  const MoreEntry(
    this.title,
    this.icon,
    this.route, {
    this.perm,
    this.section = MdSection.info,
    this.part = MorePart.daily,
    this.note,
  });

  final String title;
  final IconData icon;
  final String route;
  final String? perm;
  final MdSection section;
  final MorePart part;

  /// What it is for, under the title of a row.
  final String? note;
}

/// The entries of المزيد. The router holds every page under `/more` to the permission of its entry.
const List<MoreEntry> kMoreEntries = [
  MoreEntry(
    'الحضور',
    Icons.fact_check_outlined,
    '/more/attendance',
    perm: 'view_attendance',
    section: MdSection.attendance,
  ),
  MoreEntry(
    'الواجب',
    Icons.assignment_outlined,
    '/more/homework',
    perm: 'view_homework',
    section: MdSection.homework,
  ),
  MoreEntry(
    'الامتحانات',
    Icons.quiz_outlined,
    '/more/exams',
    perm: 'view_exams',
    section: MdSection.exam,
  ),
  MoreEntry(
    'بنك الأسئلة',
    Icons.library_books_outlined,
    kQuestionBankRoute,
    perm: 'create_exams',
    section: MdSection.exam,
  ),
  MoreEntry(
    'محتاجين متابعة',
    Icons.flag_outlined,
    kFollowUpRoute,
    perm: 'view_students',
    section: MdSection.people,
  ),
  MoreEntry(
    'رسائل واتساب',
    Icons.chat_outlined,
    kWhatsAppRoute,
    perm: kWhatsAppPermission,
    section: MdSection.message,
  ),
  MoreEntry(
    'المتأخرات',
    Icons.money_off_outlined,
    '/more/unpaid',
    perm: 'view_invoices',
    section: MdSection.money,
    part: MorePart.money,
  ),
  MoreEntry(
    'التقارير',
    Icons.bar_chart_outlined,
    '/more/reports',
    perm: 'view_reports',
    section: MdSection.money,
    part: MorePart.money,
  ),
  MoreEntry(
    'ملزمة أو كتاب',
    Icons.menu_book_outlined,
    kGroupExtraRoute,
    perm: 'edit_invoices',
    section: MdSection.money,
    part: MorePart.money,
  ),
  MoreEntry(
    'طلبات التسجيل',
    Icons.how_to_reg_outlined,
    kRegistrationsRoute,
    perm: 'view_students',
    section: MdSection.people,
    part: MorePart.manage,
    note: 'اللي سجّلوا من صفحتك',
  ),
  MoreEntry(
    'المساعدين',
    Icons.badge_outlined,
    '/more/employees',
    perm: 'manage_employees',
    part: MorePart.manage,
    note: 'مين معاك، ويقدر يعمل إيه',
  ),
  MoreEntry(
    'مين عمل إيه',
    Icons.manage_search_rounded,
    kActivityRoute,
    perm: 'manage_employees',
    part: MorePart.manage,
    note: 'دفعة اتلغت، سعر اتغيّر، طالب اتحذف',
  ),
  MoreEntry(
    'الإعدادات',
    Icons.settings_outlined,
    '/more/settings',
    perm: 'manage_settings',
    part: MorePart.manage,
    note: 'بياناتك وقواعد الفواتير وصفحتك',
  ),
  // Every staff member reads the plan and usage; paying is the owner's (inside).
  MoreEntry(
    'الاشتراك',
    Icons.workspace_premium_outlined,
    kSubscriptionRoute,
    section: MdSection.home,
    part: MorePart.manage,
    note: 'الباقة والاستخدام',
  ),
  MoreEntry(
    'حالة المزامنة',
    Icons.sync,
    '/sync',
    part: MorePart.manage,
    note: 'إيه اللي لسه مارفعش للسيرفر',
  ),
];

/// المزيد: what is opened every day first, as solid blocks of their own colour, then the money, then the rest as a list.
class MorePage extends StatelessWidget {
  const MorePage({super.key, this.registrations});

  /// Counts who waits for an answer.
  final RegistrationsAccess? registrations;

  @override
  Widget build(BuildContext context) {
    final seen = [
      for (final e in kMoreEntries)
        if (e.perm == null || context.can(e.perm!)) e,
    ];
    Iterable<MoreEntry> of(MorePart p) => seen.where((e) => e.part == p);
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 24),
      children: [
        _Tiles(of(MorePart.daily)),
        if (of(MorePart.money).isNotEmpty) ...[
          const Padding(
            padding: EdgeInsetsDirectional.only(top: 18, bottom: 10),
            child: SectionTitle('الفلوس'),
          ),
          _Tiles(of(MorePart.money)),
        ],
        const SizedBox(height: 18),
        MdListGroup(
          children: [
            for (final e in of(MorePart.manage))
              MdListRow(
                title: e.title,
                subtitle: e.note,
                leading: MdIconTile(e.icon, section: e.section),
                trailing: e.route == kRegistrationsRoute
                    ? _Waiting(registrations)
                    : const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => context.push(e.route),
              ),
            const MdListRow(
              title: kContactLabel,
              subtitle: 'سؤال، أو حاجة وقفت معاك',
              leading: MdIconTile(
                Icons.support_agent_outlined,
                section: MdSection.message,
              ),
              trailing: Icon(Icons.open_in_new_rounded, size: 20),
              onTap: openContact,
            ),
            // Every signed-in role may log out (ruling P3-LOGOUT).
            MdListRow(
              title: 'تسجيل الخروج',
              leading: const MdIconTile(Icons.logout_rounded),
              onTap: () => showLogoutFlow(context),
            ),
          ],
        ),
      ],
    );
  }
}

/// How many wait to be answered, where the arrow would be.
class _Waiting extends StatefulWidget {
  const _Waiting(this.registrations);

  final RegistrationsAccess? registrations;

  @override
  State<_Waiting> createState() => _WaitingState();
}

class _WaitingState extends State<_Waiting> {
  late final _stream = widget.registrations?.watch();

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _stream,
    builder: (context, snap) {
      final n = snap.data?.length ?? 0;
      return n == 0
          ? const Icon(Icons.chevron_right_rounded, size: 20)
          : MdPill(label: '$n', tone: MdPillTone.warn);
    },
  );
}

/// [entries] three to a row.
class _Tiles extends StatelessWidget {
  const _Tiles(this.entries);

  final Iterable<MoreEntry> entries;

  @override
  Widget build(BuildContext context) => GridView(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    padding: EdgeInsets.zero,
    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 150,
      mainAxisExtent: 66 + MediaQuery.textScalerOf(context).scale(40),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
    ),
    children: [
      for (final e in entries)
        _MoreTile(
          title: e.title,
          icon: e.icon,
          section: e.section,
          onTap: () => context.push(e.route),
        ),
    ],
  );
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.title,
    required this.icon,
    required this.section,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final MdSection section;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (fill, on) = MdColors.of(context).solid(section);
    return Semantics(
      button: true,
      child: MdCard(
        fill: fill,
        onFill: on,
        padding: const EdgeInsetsDirectional.fromSTEB(12, 13, 8, 10),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 29, color: on),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                title,
                maxLines: 1,
                style: MdType.body.copyWith(
                  color: on,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
