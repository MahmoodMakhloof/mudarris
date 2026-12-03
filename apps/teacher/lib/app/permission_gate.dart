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
