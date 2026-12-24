import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../features/auth/auth_cubit.dart';

const kViewGroups = 'view_groups';
const kEditGroups = 'edit_groups';
const kViewStudents = 'view_students';
const kEditStudents = 'edit_students';
const kDeleteStudents = 'delete_students';
const kSendWhatsapp = 'send_whatsapp';
const kManageBackup = 'manage_backup';

/// No assistant has it: only the owner passes. For what nothing brings back.
const kOwnerOnly = 'owner';

/// The claims of the signed-in user, when the state has any.
Claims? claimsOf(AuthState s) => switch (s) {
  AuthReady(:final claims) => claims,
  AuthLocked(:final claims) => claims,
  _ => null,
};

extension PermissionContext on BuildContext {
  /// Whether the signed-in user may [perm] (`PermissionSet.has`: the owner may do
  /// everything). Rebuilds the widget when the claims change. Without a session
  /// nothing is allowed.
  bool can(String perm) {
    final claims = claimsOf(watch<AuthCubit>().state);
    return claims != null && PermissionSet.fromClaims(claims).has(perm);
  }

  /// The same answer once, outside `build` (a callback, or after an await).
  bool canNow(String perm) {
    final claims = claimsOf(read<AuthCubit>().state);
    return claims != null && PermissionSet.fromClaims(claims).has(perm);
  }
}

/// Renders [child] only when the user holds [perm]; nothing otherwise.
class PermissionGate extends StatelessWidget {
  const PermissionGate({super.key, required this.perm, required this.child});

  final String perm;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      context.can(perm) ? child : const SizedBox.shrink();
}
