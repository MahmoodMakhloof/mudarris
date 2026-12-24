import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/di.dart';
import '../../app/env.dart';
import '../../core/labels.dart';
import '../../core/url_opener.dart';

/// `/settings`: theme (follows the system, no override in v1), notifications,
/// keys, about, and two pages of the website: «كلّمنا» and what is kept about whom.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    Widget row(
      Key key,
      IconData icon,
      String title, {
      String? subtitle,
      VoidCallback? onTap,
      String? page,
      MdSection section = MdSection.info,
    }) => MdListRow(
      key: key,
      leading: MdIconTile(icon, section: section, size: 40),
      title: title,
      subtitle: subtitle,
      trailing: onTap == null && page == null
          ? null
          : Icon(
              page == null
                  ? Icons.chevron_right_rounded
                  : Icons.open_in_new_rounded,
              color: c.textMuted,
              size: 20,
            ),
      onTap: page == null
          ? onTap
          : () => getIt<UrlOpener>().open(Env.page(page)),
    );
    return Scaffold(
      appBar: const MdAppBar(title: settingsTitle),
      body: ListView(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        children: [
          MdListGroup(
            children: [
              // Informational: the app follows the system theme, nothing to set.
              row(
                const Key('settings-theme'),
                Icons.brightness_6_outlined,
                settingsTheme,
                subtitle: settingsThemeSystem,
              ),
              row(
                const Key('settings-open-notifications'),
                Icons.notifications_none,
                settingsNotifications,
                section: MdSection.message,
                onTap: () => context.push('/notifications'),
              ),
              row(
                const Key('settings-open-keys'),
                Icons.key_outlined,
                settingsKeys,
                section: MdSection.people,
                onTap: () => context.push('/settings/keys'),
              ),
              row(
                const Key('settings-open-about'),
                Icons.info_outline,
                settingsAbout,
                section: MdSection.home,
                onTap: () => context.push('/settings/about'),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s4),
          MdListGroup(
            children: [
              row(
                const Key('settings-contact'),
                Icons.support_agent_outlined,
                settingsContact,
                subtitle: settingsContactNote,
                section: MdSection.message,
                page: '/contact',
              ),
              row(
                const Key('settings-privacy'),
                Icons.shield_outlined,
                settingsPrivacy,
                subtitle: settingsPrivacyNote,
                page: '/privacy',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
