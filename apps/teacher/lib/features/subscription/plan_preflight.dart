import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';

import '../../data/repos/billing_repository.dart';
import 'upgrade_sheet.dart';

/// Asks the server (online only) whether a create of [resource] (`student` | `group`) would be
/// refused by the plan, so the teacher sees the upgrade sheet instead of a row that appears and
/// is then removed after the flush. Returns null when allowed, or when the server cannot be
/// reached in [timeout]: offline creates still queue (the server decides at flush, spec 8).
///
/// Groups are only gated by suspension; students also by the plan limit.
Future<PlanLimitInfo?> planPreflight(
  BillingAccess? billing,
  String resource, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  if (billing == null) return null;
  try {
    final i = await billing.subscription().timeout(timeout);
    final blocked =
        i.status == SubStatus.suspended || i.status == SubStatus.cancelled;
    if (blocked) return PlanLimitInfo(suspended: true, resource: resource);
    if (resource == 'student') {
      final max = i.maxStudents;
      if (max != null && i.usage.students >= max) {
        return PlanLimitInfo(
          resource: 'student',
          limit: max,
          used: i.usage.students,
        );
      }
    }
  } on Object {
    // Offline, slow or refused for another reason: queue it and let the server decide.
  }
  return null;
}
