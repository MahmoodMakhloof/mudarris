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
  const MoreEntry(this.title, this.icon, this.route, {this.perm});

  final String title;
  final IconData icon;
  final String route;
  final String? perm;
}

/// The entries of المزيد. Destinations other than the sync status page are
/// filled in by later tasks; until then their route shows «قريبًا».
const List<MoreEntry> kMoreEntries = [
  MoreEntry(
    'الحضور',
    Icons.fact_check_outlined,
    '/more/attendance',
    perm: 'view_attendance',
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
  ),
  MoreEntry(
    'المتأخرات',
    Icons.money_off_outlined,
    '/more/unpaid',
    perm: 'view_invoices',
  ),
  MoreEntry(
    'الامتحانات',
    Icons.quiz_outlined,
    '/more/exams',
    perm: 'view_exams',
  ),
  MoreEntry(
    'بنك الأسئلة',
    Icons.library_books_outlined,
    kQuestionBankRoute,
    perm: 'create_exams',
  ),
  MoreEntry(
    'قوالب واتساب',
    Icons.chat_outlined,
    kWhatsAppRoute,
    perm: kWhatsAppPermission,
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
  MoreEntry('الاشتراك', Icons.workspace_premium_outlined, kSubscriptionRoute),
  MoreEntry('حالة المزامنة', Icons.sync, '/sync'),
];

class MorePage extends StatelessWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        for (final e in kMoreEntries)
          _gate(
            e.perm,
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: MdListRow(
                title: e.title,
                leading: Icon(e.icon, color: MdColors.of(context).textMuted),
                onTap: () => context.push(e.route),
              ),
            ),
          ),
        // Every signed-in role may log out (ruling P3-LOGOUT).
        MdListRow(
          title: 'تسجيل الخروج',
          leading: Icon(Icons.logout, color: MdColors.of(context).textMuted),
          onTap: () => showLogoutFlow(context),
        ),
      ],
    );
  }

  Widget _gate(String? perm, Widget child) =>
      perm == null ? child : PermissionGate(perm: perm, child: child);
}
