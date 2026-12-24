import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/contact.dart';
import '../../core/md_confirm.dart';
import '../../data/repos/billing_repository.dart';
import '../money/money_labels.dart';
import 'billing_labels.dart';
import 'plans_sheet.dart';
import 'subscription_cubit.dart';
import 'subscription_routes.dart';
import 'usage_bar.dart';

const kOfflineCheckoutHintAr =
    'محتاج اتصال بالإنترنت عشان تدفع أو تغيّر الباقة.';

/// المزيد > الاشتراك. Every staff member reads the plan, status and usage; the paying
/// actions (checkout, auto-renew, cancel, payments, referral) are owner only and never
/// built for anyone else. Works offline from the cached feed summary (no payment).
class SubscriptionPage extends StatelessWidget {
  const SubscriptionPage({
    super.key,
    required this.billing,
    this.open,
    this.isOwner,
  });

  final BillingAccess billing;

  /// Opens checkout and share links; the platform launcher when null.
  final UrlOpener? open;

  /// Overrides the owner check (tests); the signed-in role when null.
  final bool? isOwner;

  @override
  Widget build(BuildContext context) => _Host(
    billing: billing,
    open: open ?? launchExternalUrl,
    isOwner: isOwner ?? isOwnerOfContext(context),
  );
}

class _Host extends StatefulWidget {
  const _Host({
    required this.billing,
    required this.open,
    required this.isOwner,
  });

  final BillingAccess billing;
  final UrlOpener open;
  final bool isOwner;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with WidgetsBindingObserver {
  late final SubscriptionCubit _cubit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cubit = SubscriptionCubit(
      widget.billing,
      widget.open,
      isOwner: widget.isOwner,
    )..load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cubit.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _cubit.onResumed();
  }

  @override
  Widget build(BuildContext context) => BlocProvider.value(
    value: _cubit,
    child: Scaffold(
      appBar: const MdAppBar(title: 'الاشتراك', section: MdSection.home),
      body: BlocBuilder<SubscriptionCubit, SubscriptionState>(
        builder: (context, s) => switch (s) {
          SubscriptionLoading() => const Center(
            child: CircularProgressIndicator(),
          ),
          SubscriptionError(:final message) => Center(
            child: MdEmptyState(
              key: const Key('subError'),
              title: message,
              action: MdButton(
                key: const Key('subRetry'),
                label: 'جرّب تاني',
                onPressed: _cubit.load,
              ),
            ),
          ),
          SubscriptionReady() => _ReadyBody(
            state: s,
            billing: widget.billing,
            open: widget.open,
            isOwner: widget.isOwner,
          ),
        },
      ),
    ),
  );
}

class _ReadyBody extends StatelessWidget {
  const _ReadyBody({
    required this.state,
    required this.billing,
    required this.open,
    required this.isOwner,
  });

  final SubscriptionReady state;
  final BillingAccess billing;
  final UrlOpener open;
  final bool isOwner;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final c = MdColors.of(context);
    final cubit = context.read<SubscriptionCubit>();
    final info = s.info;
    final summary = s.summary;
    final status = info?.status ?? summary?.status ?? SubStatus.unknown;
    final planName = info?.planName ?? summary?.planName ?? '';
    final maxStudents = info != null ? info.maxStudents : summary?.maxStudents;
    final maxAssistants = info?.maxAssistants ?? summary?.maxAssistants ?? 0;
    final days = info?.daysLeft;
    final end = info?.currentPeriodEnd ?? summary?.currentPeriodEnd;
    final trialEnd = info?.trialEndsAt ?? summary?.trialEndsAt;
    final paymentsOpen = info?.paymentsOpen ?? true;
    final on = MdSection.home.on;
    return RefreshIndicator(
      onRefresh: cubit.refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
        children: [
          MdBand(
            overlap: MdCard(
              raised: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (info != null) ...[
                    UsageBar(
                      key: const Key('usageStudents'),
                      label: 'الطلاب',
                      used: info.usage.students,
                      limit: maxStudents,
                    ),
                    const SizedBox(height: MdSpace.s3),
                    UsageBar(
                      key: const Key('usageAssistants'),
                      label: 'المساعدين',
                      used: info.usage.assistants,
                      limit: maxAssistants,
                    ),
                  ] else ...[
                    // Offline: the cached limits only (usage needs the server).
                    Text(
                      'حد الطلاب: ${limitLabelAr(maxStudents)}',
                      key: const Key('limitStudents'),
                      style: MdType.bodyStrong.copyWith(color: c.text),
                    ),
                    const SizedBox(height: MdSpace.s1),
                    Text(
                      'حد المساعدين: $maxAssistants',
                      key: const Key('limitAssistants'),
                      style: MdType.bodyStrong.copyWith(color: c.text),
                    ),
                  ],
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (s.offline) ...[
                  Text(
                    'مفيش إنترنت. دي آخر بيانات محفوظة على الموبايل.',
                    key: const Key('offlineNote'),
                    style: MdType.body.copyWith(color: on),
                  ),
                  const SizedBox(height: MdSpace.s3),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'باقة $planName',
                        key: const Key('planName'),
                        style: MdType.displayL.copyWith(color: on),
                      ),
                    ),
                    MdPill(
                      key: const Key('statusPill'),
                      label: statusLabelAr(status),
                      tone: switch (status) {
                        SubStatus.active => MdPillTone.ok,
                        SubStatus.trial => MdPillTone.soft,
                        SubStatus.pastDue ||
                        SubStatus.suspended => MdPillTone.warn,
                        _ => MdPillTone.neutral,
                      },
                    ),
                  ],
                ),
                if (status == SubStatus.trial && !paymentsOpen)
                  // No trial ends while nobody can pay.
                  Text(
                    kErrorMessagesAr['payments_closed']!,
                    key: const Key('periodNote'),
                    style: MdType.body.copyWith(color: on),
                  )
                else if (status == SubStatus.trial && trialEnd != null)
                  Text(
                    days == null
                        ? 'الفترة التجريبية لحد ${dateLabel(lastMomentOf(trialEnd))}'
                        : trialDaysLeftAr(days),
                    key: const Key('periodNote'),
                    style: MdType.titleM.copyWith(color: on),
                  )
                else if (end != null)
                  Text(
                    status == SubStatus.active
                        ? 'ساري لحد ${dateLabel(lastMomentOf(end))}'
                        : 'خلص يوم ${dateLabel(lastMomentOf(end))}',
                    key: const Key('periodNote'),
                    style: MdType.titleM.copyWith(color: on),
                  ),
                if (info?.cancelAtPeriodEnd ??
                    summary?.cancelAtPeriodEnd ??
                    false)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
                    child: Text(
                      'التجديد الأوتوماتيك متوقف.',
                      style: MdType.body.copyWith(color: on),
                    ),
                  ),
                if (status == SubStatus.suspended) ...[
                  const SizedBox(height: MdSpace.s2),
                  Text(
                    'بياناتك كلها محفوظة. تقدر تتصفحها وتسجّل الحضور والمدفوعات، '
                    'وإضافة جديد هترجع أول ما الاشتراك يتجدد.',
                    key: const Key('suspendedNote'),
                    style: MdType.body.copyWith(color: on),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: MdSpace.s4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _below(context),
            ),
          ),
        ],
      ),
    );
  }

  /// Paying, renewing, past payments and the invitation, each for who may use it.
  List<Widget> _below(BuildContext context) {
    final s = state;
    final c = MdColors.of(context);
    final cubit = context.read<SubscriptionCubit>();
    final info = s.info;
    final summary = s.summary;
    final status = info?.status ?? summary?.status ?? SubStatus.unknown;
    final planCode = info?.planCode ?? summary?.planCode ?? '';
    final planName = info?.planName ?? summary?.planName ?? '';
    final paymentsOpen = info?.paymentsOpen ?? true;
    final canPay = isOwner && kBillingInAppCta && paymentsOpen;
    // A plan taken off sale is still renewed by whoever paid for it, and by nobody else.
    final canRenewSame =
        info?.currentPeriodEnd != null ||
        (s.plans ?? const []).any((p) => p.code == planCode);
    return [
      if (s.notice != null) ...[
        const SizedBox(height: MdSpace.s3),
        Text(
          s.notice!,
          key: const Key('subNotice'),
          style: MdType.body.copyWith(color: c.warn),
        ),
      ],
      // A full plan, or one that has to start again: until payments open the platform does it by hand.
      if (isOwner && !paymentsOpen) ...[
        const SizedBox(height: MdSpace.s4),
        Text(
          'محتاج باقة أكبر، أو عندك سؤال عن اشتراكك؟',
          style: MdType.body.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: MdSpace.s2),
        MdButton(
          key: const Key('contactButton'),
          label: kContactLabel,
          expand: true,
          onPressed: () =>
              open(contactUri, mode: LaunchMode.externalApplication),
        ),
      ],
      if (canPay) ...[
        const SizedBox(height: MdSpace.s4),
        MdButton(
          key: const Key('upgradeButton'),
          label: _ctaLabel(status),
          expand: true,
          loading: s.busy,
          // Offline: nothing to pay with; the hint below says why.
          onPressed: s.offline || s.busy
              ? null
              : () => showPlansSheet(
                  context,
                  plans: planChoices(s.plans, summary),
                  currentPlan: planCode,
                  status: status,
                  currentInterval: info?.interval,
                  onPick: cubit.checkout,
                ),
        ),
        if (s.offline)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
            child: Text(
              kOfflineCheckoutHintAr,
              key: const Key('offlineHint'),
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
          ),
        if (_needsRenew(status) && !s.offline && canRenewSame) ...[
          const SizedBox(height: MdSpace.s2),
          MdButton(
            key: const Key('renewSamePlan'),
            label: 'جدّد نفس الباقة ($planName)',
            kind: MdButtonKind.ghost,
            expand: true,
            onPressed: s.busy
                ? null
                : () => cubit.checkout(planCode, info?.interval ?? 'month'),
          ),
        ],
      ],
      if (canPay && info != null && !s.offline) ...[
        const SizedBox(height: MdSpace.s4),
        _AutoRenewRow(info: info, busy: s.busy),
      ],
      if (isOwner && !s.offline) ...[
        const SizedBox(height: MdSpace.s4),
        _PaymentsSection(
          key: ValueKey('pay${s.refreshTick}'),
          billing: billing,
        ),
        const SizedBox(height: MdSpace.s4),
        _ReferralSection(
          key: ValueKey('ref${s.refreshTick}'),
          billing: billing,
          open: open,
        ),
      ],
    ];
  }

  static bool _needsRenew(SubStatus s) =>
      s == SubStatus.pastDue ||
      s == SubStatus.suspended ||
      s == SubStatus.cancelled;

  static String _ctaLabel(SubStatus s) => switch (s) {
    SubStatus.trial => 'اشترك دلوقتي',
    SubStatus.active => 'تغيير الباقة',
    _ => 'جدّد الاشتراك',
  };
}

class _AutoRenewRow extends StatelessWidget {
  const _AutoRenewRow({required this.info, required this.busy});

  final SubscriptionInfo info;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<SubscriptionCubit>();
    final canToggle = info.card != null || info.autoRenew;
    final card = info.card;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MdListRow(
          key: const Key('autoRenewRow'),
          title: 'التجديد الأوتوماتيك',
          subtitle: card == null
              ? 'بيتفعّل بعد أول دفع بالكارت.'
              : 'الكارت المحفوظ ••••${card.last4}',
          trailing: Switch(
            key: const Key('autoRenewSwitch'),
            value: info.autoRenew,
            onChanged: busy || !canToggle ? null : cubit.setAutoRenew,
          ),
        ),
        const SizedBox(height: MdSpace.s2),
        if (info.cancelAtPeriodEnd)
          MdButton(
            key: const Key('resumeButton'),
            label: 'استأنف الاشتراك',
            kind: MdButtonKind.ghost,
            expand: true,
            onPressed: busy ? null : cubit.resumeRenewal,
          )
        else if (info.status == SubStatus.active)
          MdButton(
            key: const Key('cancelButton'),
            label: 'إلغاء الاشتراك',
            kind: MdButtonKind.danger,
            expand: true,
            onPressed: busy
                ? null
                : () async {
                    final yes = await showMdConfirm(
                      context,
                      title: 'إلغاء الاشتراك',
                      body:
                          'هيفضل شغال لحد آخر يوم مدفوع، وبعدها مش هيتجدد. '
                          'بياناتك هتفضل محفوظة.',
                      confirmLabel: 'إلغاء الاشتراك',
                      cancelLabel: 'رجوع',
                      confirmKind: MdButtonKind.danger,
                      confirmKey: const Key('cancelConfirm'),
                    );
                    if (yes == true) await cubit.cancelRenewal();
                  },
          ),
      ],
    );
  }
}

class _PaymentsSection extends StatefulWidget {
  const _PaymentsSection({super.key, required this.billing});
  final BillingAccess billing;

  @override
  State<_PaymentsSection> createState() => _PaymentsSectionState();
}

class _PaymentsSectionState extends State<_PaymentsSection> {
  late final Future<List<PaymentRow>> _rows = widget.billing.payments();

  static String _status(String s) => switch (s) {
    'success' => 'تم',
    'pending' => 'مستنيين الدفع',
    'failed' => 'فشل',
    'refunded' => 'رجعت',
    _ => s,
  };

  @override
  Widget build(BuildContext context) => FutureBuilder<List<PaymentRow>>(
    future: _rows,
    builder: (context, snap) {
      final rows = snap.data;
      if (rows == null || rows.isEmpty) return const SizedBox.shrink();
      final c = MdColors.of(context);
      return Column(
        key: const Key('paymentsSection'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('المدفوعات', style: MdType.titleL.copyWith(color: c.text)),
          const SizedBox(height: MdSpace.s2),
          MdListGroup(
            children: [
              for (final p in rows.take(10))
                MdListRow(
                  title: '${p.planName} · ${egp(p.amount)}',
                  subtitle:
                      '${dateLabel(p.paidAt ?? p.createdAt)} · '
                      '${_status(p.status)}',
                ),
            ],
          ),
        ],
      );
    },
  );
}

class _ReferralSection extends StatefulWidget {
  const _ReferralSection({
    super.key,
    required this.billing,
    required this.open,
  });
  final BillingAccess billing;
  final UrlOpener open;

  @override
  State<_ReferralSection> createState() => _ReferralSectionState();
}

class _ReferralSectionState extends State<_ReferralSection> {
  late final Future<ReferralInfo> _info = widget.billing.referral();

  @override
  Widget build(BuildContext context) => FutureBuilder<ReferralInfo>(
    future: _info,
    builder: (context, snap) {
      final r = snap.data;
      final code = r?.code;
      if (r == null || code == null) return const SizedBox.shrink();
      final c = MdColors.of(context);
      final link = r.link ?? code;
      return MdCard(
        key: const Key('referralCard'),
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'ادعي مدرس زميلك',
              style: MdType.titleL.copyWith(color: c.text),
            ),
            const SizedBox(height: MdSpace.s1),
            Text(
              'كل واحد فيكم ياخد شهر هدية لما زميلك يدفع أول مرة.',
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: MdSpace.s2),
            Text(
              code,
              key: const Key('referralCode'),
              textDirection: TextDirection.ltr,
              style: MdType.headline.copyWith(color: c.primaryText),
            ),
            const SizedBox(height: MdSpace.s2),
            Text(
              'الشهور اللي كسبتها السنة دي: ${r.monthsGrantedThisYear}',
              key: const Key('referralMonths'),
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: MdSpace.s3),
            Row(
              children: [
                Expanded(
                  child: MdButton(
                    key: const Key('referralCopy'),
                    label: 'انسخ الكود',
                    kind: MdButtonKind.ghost,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: code));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('اتنسخ الكود')),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: MdSpace.s2),
                Expanded(
                  child: MdButton(
                    key: const Key('referralShare'),
                    label: 'ابعته واتساب',
                    onPressed: () => widget.open(
                      Uri.https('wa.me', '/', {
                        'text': 'جرّب مدرِس لإدارة مجموعاتك وحساباتك: $link',
                      }),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
