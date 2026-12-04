import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import 'billing_labels.dart';
import 'subscription_routes.dart';

/// What a plan-limit or suspension refusal told us.
class PlanLimitInfo {
  const PlanLimitInfo({
    this.suspended = false,
    this.resource,
    this.limit,
    this.used,
  });

  /// `subscription_suspended` (creation is read only) rather than a full plan.
  final bool suspended;

  /// `student` / `assistant` / `group` (null when the refusal carried no details).
  final String? resource;
  final int? limit;
  final int? used;

  /// From a REST refusal; null when [e] is neither a plan-limit nor a suspension.
  static PlanLimitInfo? fromException(Object e) {
    if (e is! ApiException || !(e.isPlanLimit || e.isSuspended)) return null;
    return PlanLimitInfo(
      suspended: e.isSuspended,
      resource: e.resource,
      limit: e.limit,
      used: e.used,
    );
  }

  /// From a rejected command's stored [code] and optional `details`; null otherwise.
  static PlanLimitInfo? fromRejection(
    String? code, [
    Map<String, dynamic>? details,
  ]) {
    if (code != 'plan_limit_reached' && code != 'subscription_suspended') {
      return null;
    }
    return PlanLimitInfo(
      suspended: code == 'subscription_suspended',
      resource: details?['resource'] as String?,
      limit: details?['limit'] as int?,
      used: details?['used'] as int?,
    );
  }

  /// The headline. Plain words: no "blocked", no error codes.
  String get title => suspended ? 'الاشتراك متوقف مؤقتًا' : 'وصلت للحد الأقصى';

  String body({required bool isOwner}) {
    if (suspended) {
      return 'بياناتك كلها محفوظة وتقدر تتصفحها وتسجّل الحضور والمدفوعات '
          'زي ما أنت. إضافة طلاب أو مساعدين أو مجموعات هتشتغل تاني أول ما '
          'الاشتراك يتجدد.';
    }
    final what = resourceNameAr(resource);
    final count = limit == null ? '' : ': وصلت ${used ?? limit} من $limit';
    final hint = isOwner
        ? 'رقّي الباقة عشان تكمّل.'
        : 'اطلب من صاحب الحساب يرقّي الباقة.';
    return 'وصلت للحد الأقصى من $what في باقتك$count. $hint';
  }
}

/// The sheet shown when a create is refused by the plan. The queued commands are never
/// touched: this only explains and (for the owner) points at the subscription screen.
abstract final class UpgradeSheet {
  static Future<void> show(
    BuildContext context,
    PlanLimitInfo info, {
    bool? isOwner,
    VoidCallback? onUpgrade,
  }) {
    final owner = isOwner ?? isOwnerOfContext(context);
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: MdColors.of(context).surfaceRaised,
      barrierColor: MdColors.of(context).scrim,
      isScrollControlled: true,
      builder: (sheetContext) => _UpgradeBody(
        info: info,
        isOwner: owner,
        onUpgrade:
            onUpgrade ??
            () {
              Navigator.of(sheetContext).pop();
              GoRouter.of(context).push(kSubscriptionRoute);
            },
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    );
  }
}

class _UpgradeBody extends StatelessWidget {
  const _UpgradeBody({
    required this.info,
    required this.isOwner,
    required this.onUpgrade,
    required this.onClose,
  });

  final PlanLimitInfo info;
  final bool isOwner;
  final VoidCallback onUpgrade;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    // The owner is offered the upgrade only while the in-app CTA is on and the plan is
    // the reason; a suspended account renews from the subscription screen as well.
    final canUpgrade = isOwner && kBillingInAppCta;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              info.title,
              key: const Key('upgradeTitle'),
              style: MdType.titleM.copyWith(color: c.text),
            ),
            const SizedBox(height: MdSpace.s2),
            Text(
              info.body(isOwner: isOwner),
              key: const Key('upgradeBody'),
              style: MdType.body.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: MdSpace.s4),
            if (canUpgrade) ...[
              MdButton(
                key: const Key('upgradeAction'),
                label: info.suspended ? 'جدّد الاشتراك' : 'ترقية الباقة',
                expand: true,
                onPressed: onUpgrade,
              ),
              const SizedBox(height: MdSpace.s2),
            ],
            MdButton(
              key: const Key('upgradeClose'),
              label: 'تمام',
              kind: MdButtonKind.ghost,
              expand: true,
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}
