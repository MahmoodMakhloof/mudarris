import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../attendance/attendance_routes.dart';
import '../money/money_routes.dart';
import '../whatsapp/whatsapp_routes.dart';
import 'billing_labels.dart';

enum HomeBannerKind { trial, pastDue, suspended }

/// The persistent billing strip on the home screen. Plain words: a suspended account
/// says the data is safe, never "blocked" or an error code. The call to action is for
/// the owner ([onAction] null hides it).
class HomeBillingBanner extends StatelessWidget {
  const HomeBillingBanner.trial({
    super.key,
    required int this.daysLeft,
    this.onAction,
  }) : kind = HomeBannerKind.trial;

  const HomeBillingBanner.pastDue({super.key, this.onAction})
    : kind = HomeBannerKind.pastDue,
      daysLeft = null;

  const HomeBillingBanner.suspended({super.key, this.onAction})
    : kind = HomeBannerKind.suspended,
      daysLeft = null;

  final HomeBannerKind kind;
  final int? daysLeft;
  final VoidCallback? onAction;

  String get _title => switch (kind) {
    HomeBannerKind.trial => trialDaysLeftAr(daysLeft ?? 0),
    HomeBannerKind.pastDue => 'اشتراكك محتاج تجديد',
    HomeBannerKind.suspended => 'الاشتراك متوقف مؤقتًا',
  };

  String? get _body => switch (kind) {
    HomeBannerKind.trial => null,
    HomeBannerKind.pastDue =>
      'كل حاجة شغالة زي ما هي. جدّد في أقرب وقت عشان متتوقفش الإضافة.',
    HomeBannerKind.suspended =>
      'بياناتك كلها محفوظة وتقدر تتصفحها وتسجّل الحضور والمدفوعات. '
          'الإضافة هترجع أول ما الاشتراك يتجدد.',
  };

  String get _action => switch (kind) {
    HomeBannerKind.trial => 'اشترك دلوقتي',
    HomeBannerKind.pastDue => 'ادفع دلوقتي',
    HomeBannerKind.suspended => 'جدّد الاشتراك',
  };

  @override
  Widget build(BuildContext context) {
    final warn = kind != HomeBannerKind.trial;
    final body = _body;
    return MdBand(
      key: Key('billingBanner:${kind.name}'),
      section: MdSection.info,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 11, 16, 11),
      child: Builder(
        builder: (context) {
          final c = MdColors.of(context);
          return Row(
            children: [
              Icon(
                warn ? Icons.info_outline : Icons.hourglass_bottom_outlined,
                color: warn ? c.cautionFill : c.text,
              ),
              const SizedBox(width: MdSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      key: const Key('bannerTitle'),
                      style: MdType.bodyStrong.copyWith(color: c.text),
                    ),
                    if (body != null)
                      Text(
                        body,
                        key: const Key('bannerBody'),
                        style: MdType.bodyS.copyWith(color: c.textMuted),
                      ),
                  ],
                ),
              ),
              if (onAction != null) ...[
                const SizedBox(width: MdSpace.s2),
                MdButton(
                  key: const Key('bannerAction'),
                  label: _action,
                  dense: true,
                  onPressed: onAction,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The five onboarding milestones, in the server's order, with their Arabic labels.
String milestoneLabelAr(String key) => switch (key) {
  'group_created' => 'أنشئ مجموعة',
  'students_added' => 'ضيف الطلاب',
  'attendance_taken' => 'سجّل حضور',
  'invoices_issued' => 'ابدأ حسابات الشهر',
  'family_code_shared' => 'شارك أكواد أولياء الأمور',
  _ => key,
};

/// Where a milestone is done.
String milestoneRoute(String key) => switch (key) {
  'group_created' => '/groups/new',
  'students_added' => '/students/import',
  'attendance_taken' => kAttendanceRoute,
  'invoices_issued' => kUnpaidRoute,
  'family_code_shared' => sendRoute(SendTo.codes),
  _ => '/home',
};

/// «ابدأ بسرعة X/5»: what is left to set up. Each line opens the page it is done on, and the next one is the button.
/// Hidden (nothing built) when every milestone is reached or there are none. Milestones are tracked by the server, never
/// by the app.
class OnboardingChecklistCard extends StatelessWidget {
  const OnboardingChecklistCard({
    super.key,
    required this.onboarding,
    this.onOpen,
  });

  final Onboarding onboarding;

  /// Opens the page of a milestone, by its key.
  final void Function(String key)? onOpen;

  @override
  Widget build(BuildContext context) {
    if (onboarding.items.isEmpty || onboarding.complete) {
      return const SizedBox.shrink();
    }
    final c = MdColors.of(context).paper;
    final open = onOpen;
    final next = onboarding.items.where((i) => !i.done).first;
    return MdCard(
      key: const Key('onboardingChecklist'),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'ابدأ بسرعة',
                  style: MdType.titleL.copyWith(color: c.text),
                ),
              ),
              MdPill(
                key: const Key('checklistCount'),
                label: '${onboarding.doneCount}/${onboarding.items.length}',
                tone: MdPillTone.soft,
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s1),
          for (final i in onboarding.items)
            Semantics(
              button: open != null && !i.done,
              child: InkWell(
                key: Key('milestone:${i.key}'),
                borderRadius: BorderRadius.circular(MdRadius.md),
                onTap: open == null || i.done ? null : () => open(i.key),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Row(
                    children: [
                      Icon(
                        i.done
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 22,
                        color: i.done ? c.ok : c.textMuted,
                      ),
                      const SizedBox(width: MdSpace.s2),
                      Expanded(
                        child: Text(
                          milestoneLabelAr(i.key),
                          style: MdType.body.copyWith(
                            color: i.done ? c.textMuted : c.text,
                            fontWeight: i == next ? FontWeight.w700 : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (open != null) ...[
            const SizedBox(height: MdSpace.s2),
            MdButton(
              key: const Key('nextMilestone'),
              label: milestoneLabelAr(next.key),
              expand: true,
              onPressed: () => open(next.key),
            ),
          ],
        ],
      ),
    );
  }
}
