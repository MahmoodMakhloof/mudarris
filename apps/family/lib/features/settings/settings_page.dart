import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';

/// `/settings`: theme (follows the system, no override in v1), notifications,
/// keys and about.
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
      MdSection section = MdSection.info,
    }) => MdListRow(
      key: key,
      leading: MdIconTile(icon, section: section, size: 40),
      title: title,
      subtitle: subtitle,
      trailing: onTap == null
          ? null
          : Icon(Icons.chevron_right_rounded, color: c.textMuted, size: 20),
      onTap: onTap,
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
        ],
      ),
    );
  }
}
