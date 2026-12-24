import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/contact.dart';
import '../../app/env.dart';
import '../../app/permission_gate.dart';
import '../money/receipt_share.dart' show LinkLauncher, launchExternal;
import '../public_page/public_page_page.dart';
import '../subscription/subscription_routes.dart';
import 'logout_flow.dart';
import 'notifications_settings_page.dart' show kNotificationsRoute;
import 'pay_to_page.dart';
import 'settings_widgets.dart';
import 'staff_settings_entry.dart';

/// Nested settings routes, matched by section prefix in the router.
const kSettingsRoutes = {
  kPublicPageRoute,
  kPageWordsRoute,
  '/more/settings/profile',
  '/more/settings/teaching',
  '/more/settings/billing',
  kPayToRoute,
  '/more/settings/exemptions',
  kNotificationsRoute,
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

  Widget _title(String t) => Padding(
    padding: const EdgeInsetsDirectional.only(top: 20, bottom: 10),
    child: SectionTitle(t),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const MdAppBar(title: 'الإعدادات'),
    body: ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        PermissionGate(
          perm: kManageSettings,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MdListGroup(
                children: [
                  _row(
                    'صفحتك',
                    'لونك ولوجوك، ورابط يتبعت، وبوستر يتعلّق',
                    Icons.storefront_outlined,
                    kPublicPageRoute,
                    MdSection.message,
                  ),
                  _row(
                    'اسمك ولقبك',
                    'زي ما بيتكتب في الرسايل والبطاقات',
                    Icons.person_outline,
                    '/more/settings/profile',
                  ),
                  _row(
                    'المواد والمراحل',
                    'بتدرّس إيه',
                    Icons.menu_book_outlined,
                    '/more/settings/teaching',
                  ),
                ],
              ),
              _title('الفلوس'),
              MdListGroup(
                children: [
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
                  if (context.can(kOwnerOnly))
                    _row(
                      'أرقام التحويل',
                      'محفظتك وإنستاباي، يشوفهم ولي الأمر جنب المطلوب',
                      Icons.send_to_mobile_outlined,
                      kPayToRoute,
                      MdSection.money,
                    ),
                  _row(
                    'أسباب الإعفاء',
                    'ليه طالب مابيدفعش مصاريف',
                    Icons.volunteer_activism_outlined,
                    '/more/settings/exemptions',
                    MdSection.money,
                  ),
                ],
              ),
              _title('الشغل'),
              MdListGroup(
                children: [
                  _row(
                    'الإشعارات',
                    'تذكير المصروفات والملخص اليومي وساعات الهدوء',
                    Icons.notifications_outlined,
                    kNotificationsRoute,
                  ),
                  _row(
                    'سر شبكة الامتحانات',
                    'للامتحانات على الواي فاي من غير نت',
                    Icons.wifi_lock_outlined,
                    '/more/settings/lan',
                    MdSection.exam,
                  ),
                  StaffSettingsEntry(onOpen: onOpen),
                  _row(
                    'الاشتراك',
                    'الباقة والاستخدام والدفع',
                    Icons.workspace_premium_outlined,
                    kSubscriptionRoute,
                    MdSection.home,
                  ),
                ],
              ),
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
