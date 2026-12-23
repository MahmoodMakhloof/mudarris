import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';

/// The row that leads to staff management; shown only with `manage_employees`.
class StaffSettingsEntry extends StatelessWidget {
  const StaffSettingsEntry({super.key, required this.onOpen});

  final void Function(String route) onOpen;

  static const route = '/more/employees';

  @override
  Widget build(BuildContext context) => PermissionGate(
    perm: 'manage_employees',
    child: MdListRow(
      title: 'المساعدين',
      subtitle: 'الكاشير والمساعدون وصلاحياتهم',
      leading: const MdIconTile(Icons.badge_outlined, size: 40),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: () => onOpen(route),
    ),
  );
}
