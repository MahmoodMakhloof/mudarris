import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../question_bank/question_bank_routes.dart';
import '../registrations/registrations_routes.dart';
import '../settings/logout_flow.dart';
import '../subscription/subscription_routes.dart';
import '../whatsapp/whatsapp_routes.dart';

/// One entry under المزيد. [perm] null means everyone sees it.
class MoreEntry {
  const MoreEntry(
    this.title,
    this.icon,
    this.route, {
    this.perm,
    this.section = MdSection.info,
  });

  final String title;
  final IconData icon;
  final String route;
  final String? perm;
  final MdSection section;
}

/// The entries of المزيد. Destinations other than the sync status page are
/// filled in by later tasks; until then their route shows «قريبًا».
const List<MoreEntry> kMoreEntries = [
  MoreEntry(
    'الحضور',
    Icons.fact_check_outlined,
    '/more/attendance',
    perm: 'view_attendance',
    section: MdSection.attendance,
  ),
  MoreEntry(
    'طلبات التسجيل',
    Icons.how_to_reg_outlined,
    kRegistrationsRoute,
    perm: 'view_students',
  ),
  MoreEntry(
    'الواجب',
    Icons.assignment_outlined,
    '/more/homework',
    perm: 'view_homework',
    section: MdSection.homework,
  ),
  MoreEntry(
    'المتأخرات',
    Icons.money_off_outlined,
    '/more/unpaid',
    perm: 'view_invoices',
    section: MdSection.money,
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
    'قوالب واتساب',
    Icons.chat_outlined,
    kWhatsAppRoute,
    perm: kWhatsAppPermission,
    section: MdSection.message,
  ),
  MoreEntry(
    'التقارير',
    Icons.bar_chart_outlined,
    '/more/reports',
    perm: 'view_reports',
  ),
  MoreEntry(
    'الموظفون',
    Icons.badge_outlined,
    '/more/employees',
    perm: 'manage_employees',
  ),
  MoreEntry(
    'الإعدادات',
    Icons.settings_outlined,
    '/more/settings',
    perm: 'manage_settings',
  ),
  // Every staff member reads the plan and usage; paying is the owner's (inside).
  MoreEntry(
    'الاشتراك',
    Icons.workspace_premium_outlined,
    kSubscriptionRoute,
    section: MdSection.money,
  ),
  MoreEntry('حالة المزامنة', Icons.sync, '/sync'),
];

/// المزيد: every section as a tile in its own colour, three to a row.
class MorePage extends StatelessWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context) {
    return GridView(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 20),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 150,
        mainAxisExtent: 76 + MediaQuery.textScalerOf(context).scale(40),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
      ),
      children: [
        for (final e in kMoreEntries)
          if (e.perm == null || context.can(e.perm!))
            _MoreTile(
              title: e.title,
              icon: e.icon,
              section: e.section,
              onTap: () => context.push(e.route),
            ),
        // Every signed-in role may log out (ruling P3-LOGOUT).
        _MoreTile(
          title: 'تسجيل الخروج',
          icon: Icons.logout_rounded,
          section: MdSection.info,
          onTap: () => showLogoutFlow(context),
        ),
      ],
    );
  }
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
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: MdCard(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 6),
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: MdIconTile(icon, section: section, size: 48)),
          const SizedBox(height: 8),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: MdType.bodyS.copyWith(fontWeight: FontWeight.w500),
          ),
        ],
      ),
    ),
  );
}
