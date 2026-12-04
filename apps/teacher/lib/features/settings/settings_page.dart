import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../subscription/subscription_routes.dart';
import 'logout_flow.dart';
import 'settings_widgets.dart';
import 'staff_settings_entry.dart';

/// Nested settings routes, matched by section prefix in the router.
const kSettingsRoutes = {
  '/more/settings/profile',
  '/more/settings/teaching',
  '/more/settings/billing',
  '/more/settings/exemptions',
  '/more/settings/notifications',
  '/more/settings/links',
  '/more/settings/lan',
  '/more/settings/calendar',
};

/// Settings home: the setting groups, staff entry and the logout row. Logout
/// owns the typed-confirmation force logout (rulings P3-6 and P3-22).
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.onOpen});

  final void Function(String route) onOpen;

  Widget _row(String title, String sub, IconData icon, String route) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
    child: Builder(
      builder: (context) => MdListRow(
        title: title,
        subtitle: sub,
        leading: Icon(icon, color: MdColors.of(context).textMuted),
        trailing: const Icon(Icons.chevron_left),
        onTap: () => onOpen(route),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('الإعدادات')),
    body: ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        PermissionGate(
          perm: kManageSettings,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _row(
                'بيانات الحساب',
                'الاسم واللقب والتواصل',
                Icons.person_outline,
                '/more/settings/profile',
              ),
              _row(
                'المواد والمراحل',
                'ما تدرّسه',
                Icons.menu_book_outlined,
                '/more/settings/teaching',
              ),
              _row(
                'قواعد الحساب والفواتير',
                'يوم الفاتورة وخصم الإخوة',
                Icons.receipt_long_outlined,
                '/more/settings/billing',
              ),
              _row(
                'تقويم الحساب',
                'شهور كاملة أو نصف أو إجازة',
                Icons.calendar_month_outlined,
                '/more/settings/calendar',
              ),
              _row(
                'أسباب الإعفاء',
                'أسباب الإعفاء من المصاريف',
                Icons.volunteer_activism_outlined,
                '/more/settings/exemptions',
              ),
              _row(
                'الإشعارات',
                'الملخص اليومي وساعات الهدوء',
                Icons.notifications_outlined,
                '/more/settings/notifications',
              ),
              _row(
                'الروابط والرابط العام',
                'صفحتك العامة وحساباتك',
                Icons.link,
                '/more/settings/links',
              ),
              _row(
                'سر شبكة الامتحانات',
                'للامتحانات على الشبكة المحلية',
                Icons.wifi_lock_outlined,
                '/more/settings/lan',
              ),
              _row(
                'الاشتراك',
                'الباقة والاستخدام والدفع',
                Icons.workspace_premium_outlined,
                kSubscriptionRoute,
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                child: StaffSettingsEntry(onOpen: onOpen),
              ),
            ],
          ),
        ),
        const SizedBox(height: MdSpace.s4),
        MdButton(
          label: 'تسجيل الخروج',
          kind: MdButtonKind.danger,
          icon: Icons.logout,
          expand: true,
          onPressed: () => showLogoutFlow(context),
        ),
      ],
    ),
  );
}
