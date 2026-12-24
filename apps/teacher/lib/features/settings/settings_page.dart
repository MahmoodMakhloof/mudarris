import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/contact.dart';
import '../../app/env.dart';
import '../../app/permission_gate.dart';
import '../money/receipt_share.dart' show LinkLauncher, launchExternal;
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
  '/more/settings/data',
};

/// Settings home: the setting groups, staff entry, «كلّمنا» for everybody, and the logout row. Logout
/// owns the typed-confirmation force logout (rulings P3-6 and P3-22).
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.onOpen, this.launch});

  final void Function(String route) onOpen;

  /// Opens «كلّمنا» (injected in tests).
  final LinkLauncher? launch;

  Widget _row(
    String title,
    String sub,
    IconData icon,
    String route, [
    MdSection section = MdSection.info,
  ]) => MdListRow(
    title: title,
    subtitle: sub,
    leading: MdIconTile(icon, section: section),
    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
    onTap: () => onOpen(route),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const MdAppBar(title: 'الإعدادات'),
    body: ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        PermissionGate(
          perm: kManageSettings,
          child: MdListGroup(
            children: [
              _row(
                'بيانات الحساب',
                'الاسم واللقب والتواصل',
                Icons.person_outline,
                '/more/settings/profile',
              ),
              _row(
                'المواد والمراحل',
                'بتدرّس إيه',
                Icons.menu_book_outlined,
                '/more/settings/teaching',
              ),
              _row(
                'قواعد الحساب والفواتير',
                'يوم الفاتورة وخصم الإخوة',
                Icons.receipt_long_outlined,
                '/more/settings/billing',
                MdSection.money,
              ),
              _row(
                'تقويم الحساب',
                'شهور كاملة أو نص شهر أو إجازة',
                Icons.calendar_month_outlined,
                '/more/settings/calendar',
                MdSection.money,
              ),
              _row(
                'أسباب الإعفاء',
                'أسباب الإعفاء من المصاريف',
                Icons.volunteer_activism_outlined,
                '/more/settings/exemptions',
                MdSection.money,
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
                MdSection.message,
              ),
              _row(
                'سر شبكة الامتحانات',
                'للامتحانات على الواي فاي من غير نت',
                Icons.wifi_lock_outlined,
                '/more/settings/lan',
                MdSection.exam,
              ),
              _row(
                'الاشتراك',
                'الباقة والاستخدام والدفع',
                Icons.workspace_premium_outlined,
                kSubscriptionRoute,
                MdSection.home,
              ),
              StaffSettingsEntry(onOpen: onOpen),
            ],
          ),
        ),
        PermissionGate(
          perm: kManageBackup,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s4),
            child: MdListGroup(
              children: [
                _row(
                  'بياناتك',
                  'نسخة منها على Excel، ومسح الحساب',
                  Icons.folder_shared_outlined,
                  '/more/settings/data',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: MdSpace.s4),
        MdListGroup(
          children: [
            MdListRow(
              key: const Key('contactRow'),
              title: kContactLabel,
              subtitle: 'سؤال، أو حاجة وقفت معاك',
              leading: const MdIconTile(
                Icons.support_agent_outlined,
                section: MdSection.message,
              ),
              trailing: const Icon(Icons.open_in_new_rounded, size: 20),
              onTap: () => openContact(launch),
            ),
            MdListRow(
              key: const Key('privacyRow'),
              title: 'الخصوصية',
              subtitle: 'بنسجّل إيه، ومين بيشوفه',
              leading: const MdIconTile(Icons.shield_outlined),
              trailing: const Icon(Icons.open_in_new_rounded, size: 20),
              onTap: () => (launch ?? launchExternal)(privacyUri),
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s4),
        MdButton(
          label: 'تسجيل الخروج',
          kind: MdButtonKind.danger,
          icon: Icons.logout,
          expand: true,
          onPressed: () => showLogoutFlow(context),
        ),
        // The first thing support asks for.
        if (Env.appVersion.isNotEmpty) ...[
          const SizedBox(height: MdSpace.s4),
          Text(
            'النسخة ${Env.appVersion}',
            textAlign: TextAlign.center,
            style: MdType.caption.copyWith(
              color: MdColors.of(context).textMuted,
            ),
          ),
        ],
      ],
    ),
  );
}
