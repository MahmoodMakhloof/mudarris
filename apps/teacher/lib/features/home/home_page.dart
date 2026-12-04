import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/billing_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/registrations_repository.dart';
import '../../l10n/gen/app_localizations.dart';
import '../auth/auth_cubit.dart';
import '../money/money_labels.dart';
import '../money/money_routes.dart';
import '../registrations/registrations_routes.dart';
import '../subscription/billing_banner.dart';
import '../subscription/subscription_routes.dart';
import 'home_cubit.dart';

const kHomeAttendanceRoute = '/more/attendance';
const kHomeUnpaidRoute = '/more/unpaid';
const kHomeInvoicesRoute = '/accounts';
const kHomeGroupsRoute = '/groups';

/// `17:00` -> `5:00 م` (western digits).
String timeLabelAr(String hhmm) {
  final p = hhmm.split(':');
  final h = int.tryParse(p.first);
  if (h == null || p.length < 2) return hhmm;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${p[1]} ${h < 12 ? 'ص' : 'م'}';
}

/// The signed-in home: the month's collection as the big gold number (money
/// only for a user who may see it), the things waiting for the teacher, and
/// today's groups. Each tile opens its feature screen through [onOpen]. Every
/// tile is gated by its view permission; a hidden figure is not built at all.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.groups,
    required this.money,
    required this.attendance,
    required this.registrations,
    required this.onOpen,
    this.profile,
    this.billingSummary,
    this.billing,
    this.now,
  });

  final GroupsAccess groups;
  final MoneyAccess money;
  final AttendanceAccess attendance;
  final RegistrationsAccess registrations;
  final ProfileAccess? profile;

  /// The cached plan and status for the billing banner; no banner without it.
  final BillingSummaryAccess? billingSummary;

  /// The onboarding checklist source (owner only); no card without it.
  final BillingAccess? billing;
  final DateTime Function()? now;

  /// Navigate to a route (a tab or a /more page).
  final void Function(String route) onOpen;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  HomeCubit? _cubit;
  String? _claimsKey;
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final auth = context.read<AuthCubit>();
    _apply(auth.state);
    _authSub = auth.stream.listen((st) {
      if (_apply(st)) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_authSub?.cancel());
    _cubit?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _cubit?.refresh();
  }

  /// One cubit per set of permissions: a role or permission change rebuilds
  /// the figures, an equal re-issue of the claims (token refresh) does not.
  /// Returns whether the cubit changed.
  bool _apply(AuthState state) {
    final claims = claimsOf(state);
    final key = claims == null
        ? null
        : '${claims.tenantId}|${claims.userId}|${claims.role}|'
              '${([...claims.perms]..sort()).join(',')}';
    if (key == _claimsKey) return false;
    _claimsKey = key;
    _cubit?.close();
    _cubit = claims == null
        ? null
        : HomeCubit(
            permissions: PermissionSet.fromClaims(claims),
            groups: widget.groups,
            money: widget.money,
            attendance: widget.attendance,
            registrations: widget.registrations,
            profile: widget.profile,
            billingSummary: widget.billingSummary,
            billing: widget.billing,
            isOwner: claims.role == 'owner',
            now: widget.now,
          );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final cubit = _cubit;
    if (cubit == null) return const SizedBox.shrink();
    return BlocProvider<HomeCubit>.value(
      value: cubit,
      child: BlocBuilder<HomeCubit, HomeState>(
        builder: (context, s) => s.loaded
            ? _HomeBody(state: s, onOpen: widget.onOpen)
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

class _HomeBody extends StatelessWidget {
  const _HomeBody({required this.state, required this.onOpen});

  final HomeState state;
  final void Function(String route) onOpen;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final c = MdColors.of(context);
    final collected = s.collectedThisMonth;
    final l10n = AppLocalizations.of(context);
    final groupRoute = context.can('view_attendance')
        ? kHomeAttendanceRoute
        : kHomeGroupsRoute;
    final tiles = <Widget>[
      if (s.showUnpaid)
        _Tile(
          key: const Key('tile:unpaid'),
          title: 'فواتير غير مدفوعة',
          count: s.unpaidCount,
          failed: s.loadFailed,
          icon: Icons.money_off_outlined,
          onTap: () => onOpen(kHomeUnpaidRoute),
        ),
      if (s.showConflicts)
        _Tile(
          key: const Key('tile:conflicts'),
          title: 'تعارضات الدفع',
          count: s.openConflicts,
          failed: s.loadFailed,
          icon: Icons.sync_problem_outlined,
          onTap: () => onOpen(kConflictsRoute),
        ),
      if (s.showRegistrations)
        _Tile(
          key: const Key('tile:registrations'),
          title: 'طلبات تسجيل جديدة',
          count: s.pendingRegistrations,
          failed: s.loadFailed,
          icon: Icons.how_to_reg_outlined,
          onTap: () => onOpen(kRegistrationsRoute),
        ),
      if (s.showAttendance)
        _Tile(
          key: const Key('tile:attendance'),
          title: 'حصص لم يُسجَّل حضورها',
          count: s.missingAttendance,
          failed: s.loadFailed,
          icon: Icons.fact_check_outlined,
          onTap: () => onOpen(kHomeAttendanceRoute),
        ),
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        if (s.loadFailed) ...[
          Row(
            key: const Key('homeLoadError'),
            children: [
              Expanded(
                child: Text(
                  'تعذّر تحميل بعض الأرقام.',
                  style: MdType.body.copyWith(color: c.warn),
                ),
              ),
              TextButton(
                key: const Key('retryHome'),
                onPressed: () => context.read<HomeCubit>().retry(),
                child: const Text('إعادة المحاولة'),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
        ],
        ..._billingStrip(s, onOpen),
        if (s.showCollected)
          GestureDetector(
            key: const Key('hero:collected'),
            behavior: HitTestBehavior.opaque,
            onTap: () => onOpen(kHomeInvoicesRoute),
            child: MdStatCard(
              caption: 'تحصيل ${monthLabelAr(s.today!.substring(0, 7))}',
              value: collected == null ? '—' : egp(collected),
              footerStart: s.unpaidCount == null
                  ? null
                  : _unpaidFooter(s.unpaidCount!, s.overdueCount ?? 0),
            ),
          )
        else if (s.groupsVisible)
          MdStatCard(
            key: const Key('hero:groups'),
            caption: 'مجموعات النهارده',
            value: '${s.todayGroups.length}',
          ),
        if (tiles.isNotEmpty) ...[
          const SizedBox(height: MdSpace.s4),
          for (final t in tiles)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: t,
            ),
        ],
        if (s.groupsVisible) ...[
          const SizedBox(height: MdSpace.s4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'مجموعات النهارده',
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
              Text(
                l10n.homeGroupsCount(s.todayGroups.length),
                style: MdType.caption.copyWith(color: c.textMuted),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          if (s.todayGroups.isEmpty)
            const MdEmptyState(
              key: Key('noGroupsToday'),
              title: 'مفيش مجموعات النهارده',
            )
          else
            for (final g in s.todayGroups)
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                child: _GroupRow(
                  key: Key('group:${g.id}'),
                  group: g,
                  day: weekdayKeyOf(s.today!),
                  onTap: () => onOpen(groupRoute),
                ),
              ),
        ],
      ],
    );
  }
}

/// The billing banner and the onboarding checklist, each followed by a gap. Pay buttons
/// are the owner's only (the server refuses everyone else); a trial banner is the
/// owner's too (it is an invitation to subscribe).
List<Widget> _billingStrip(HomeState s, void Function(String route) onOpen) {
  final b = s.billing;
  final open = s.isOwner && kBillingInAppCta
      ? () => onOpen(kSubscriptionRoute)
      : null;
  final Widget? banner = switch (b?.status) {
    SubStatus.trial when s.isOwner && s.trialDaysLeft != null =>
      HomeBillingBanner.trial(daysLeft: s.trialDaysLeft!, onAction: open),
    SubStatus.pastDue => HomeBillingBanner.pastDue(onAction: open),
    SubStatus.suspended => HomeBillingBanner.suspended(onAction: open),
    _ => null,
  };
  final o = s.onboarding;
  return [
    if (banner != null) ...[banner, const SizedBox(height: MdSpace.s3)],
    if (o != null && !o.complete && o.items.isNotEmpty) ...[
      OnboardingChecklistCard(onboarding: o),
      const SizedBox(height: MdSpace.s3),
    ],
  ];
}

/// `3 غير مدفوعة` or, when some are truly past due, `3 غير مدفوعة · 1 متأخرة`.
String _unpaidFooter(int unpaid, int overdue) =>
    overdue > 0 ? '$unpaid غير مدفوعة · $overdue متأخرة' : '$unpaid غير مدفوعة';

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.title,
    required this.count,
    this.failed = false,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final int? count;
  final bool failed;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MdListRow(
    title: title,
    leading: Icon(icon, color: MdColors.of(context).textMuted),
    trailing: MdPill(
      label: count == null ? (failed ? '—' : '…') : '$count',
      tone: (count ?? 0) == 0 ? MdPillTone.neutral : MdPillTone.warn,
    ),
    onTap: onTap,
  );
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    super.key,
    required this.group,
    required this.day,
    required this.onTap,
  });

  final GroupRow group;
  final String day;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final items = [
      for (final i in group.schedule)
        if (i.day == day) i,
    ];
    final parts = [
      if (items.isNotEmpty) timeLabelAr(items.first.time),
      if (items.isNotEmpty && (items.first.location ?? '').isNotEmpty)
        items.first.location!,
      if (group.isOnline) 'أونلاين',
    ];
    return MdListRow(
      title: group.name,
      subtitle: parts.isEmpty ? null : parts.join(' · '),
      onTap: onTap,
    );
  }
}
