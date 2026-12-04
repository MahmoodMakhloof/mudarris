import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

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
    HomeBannerKind.trial => '${daysLeftAr(daysLeft ?? 0)} في الفترة التجريبية',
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
    final c = MdColors.of(context);
    final warn = kind != HomeBannerKind.trial;
    final body = _body;
    return MdCard(
      key: Key('billingBanner:${kind.name}'),
      padding: const EdgeInsetsDirectional.all(MdSpace.s3),
      child: Row(
        children: [
          Icon(
            warn ? Icons.info_outline : Icons.hourglass_bottom_outlined,
            color: warn ? c.warn : c.goldText,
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
                    style: MdType.caption.copyWith(color: c.textMuted),
                  ),
              ],
            ),
          ),
          if (onAction != null) ...[
            const SizedBox(width: MdSpace.s2),
            MdButton(
              key: const Key('bannerAction'),
              label: _action,
              kind: warn ? MdButtonKind.primary : MdButtonKind.ghost,
              onPressed: onAction,
            ),
          ],
        ],
      ),
    );
  }
}

/// The five onboarding milestones, in the server's order, with their Arabic labels.
String milestoneLabelAr(String key) => switch (key) {
  'group_created' => 'أنشئ مجموعة',
  'students_added' => 'أضف الطلاب',
  'attendance_taken' => 'سجّل حضور',
  'invoices_issued' => 'أصدر الفواتير',
  'family_code_shared' => 'شارك أكواد أولياء الأمور',
  _ => key,
};

/// «ابدأ بسرعة X/5». Hidden (nothing built) when every milestone is reached or there
/// are none. Milestones are tracked by the server, never by the app.
class OnboardingChecklistCard extends StatelessWidget {
  const OnboardingChecklistCard({super.key, required this.onboarding});

  final Onboarding onboarding;

  @override
  Widget build(BuildContext context) {
    if (onboarding.items.isEmpty || onboarding.complete) {
      return const SizedBox.shrink();
    }
    final c = MdColors.of(context);
    return MdCard(
      key: const Key('onboardingChecklist'),
      padding: const EdgeInsetsDirectional.all(MdSpace.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'ابدأ بسرعة',
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
              MdPill(
                key: const Key('checklistCount'),
                label: '${onboarding.doneCount}/${onboarding.items.length}',
                tone: MdPillTone.goldOutline,
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          for (final i in onboarding.items)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
              child: Row(
                key: Key('milestone:${i.key}'),
                children: [
                  Icon(
                    i.done ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: 20,
                    color: i.done ? c.ok : c.textMuted,
                  ),
                  const SizedBox(width: MdSpace.s2),
                  Expanded(
                    child: Text(
                      milestoneLabelAr(i.key),
                      style: MdType.body.copyWith(
                        color: i.done ? c.textMuted : c.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
