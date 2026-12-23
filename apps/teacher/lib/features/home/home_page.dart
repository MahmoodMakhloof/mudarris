import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/billing_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/registrations_repository.dart';
import '../../l10n/gen/app_localizations.dart';
import '../attendance/attendance_routes.dart';
import '../auth/auth_cubit.dart';
import '../exams/exam_routes.dart';
import '../money/money_labels.dart';
import '../money/money_routes.dart';
import '../registrations/registrations_routes.dart';
import '../subscription/billing_banner.dart';
import '../subscription/subscription_routes.dart';
import '../whatsapp/whatsapp_routes.dart';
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

/// The signed-in home: the month's collection as the key number (money only
/// for a user who may see it), the next class, shortcuts, the things waiting
/// for the teacher and today's other groups. Each tile opens its feature screen through [onOpen]. Every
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
    final l10n = AppLocalizations.of(context);
    final seesAttendance = context.can('view_attendance');
    String groupRoute(GroupRow g) =>
        seesAttendance ? attendanceRouteFor(g.id) : kHomeGroupsRoute;
    final tiles = <Widget>[
      if (s.showUnpaid)
        _Tile(
          key: const Key('tile:unpaid'),
          title: 'فواتير غير مدفوعة',
          subtitle: (s.overdueCount ?? 0) > 0
              ? '${s.overdueCount} متأخرة'
              : null,
          count: s.unpaidCount,
          failed: s.loadFailed,
          icon: Icons.receipt_long_outlined,
          section: MdSection.money,
          onTap: () => onOpen(kHomeUnpaidRoute),
        ),
      if (s.showConflicts)
        _Tile(
          key: const Key('tile:conflicts'),
          title: 'تعارضات الدفع',
          count: s.openConflicts,
          failed: s.loadFailed,
          icon: Icons.sync_problem_outlined,
          section: MdSection.money,
          onTap: () => onOpen(kConflictsRoute),
        ),
      if (s.showRegistrations)
        _Tile(
          key: const Key('tile:registrations'),
          title: 'طلبات تسجيل جديدة',
          count: s.pendingRegistrations,
          failed: s.loadFailed,
          icon: Icons.how_to_reg_outlined,
          section: MdSection.info,
          onTap: () => onOpen(kRegistrationsRoute),
        ),
      if (s.showAttendance)
        _Tile(
          key: const Key('tile:attendance'),
          title: 'حصص لم يُسجَّل حضورها',
          count: s.missingAttendance,
          failed: s.loadFailed,
          icon: Icons.fact_check_outlined,
          section: MdSection.attendance,
          onTap: () => onOpen(kHomeAttendanceRoute),
        ),
    ];
    final next = s.groupsVisible ? s.next : null;
    final others = [
      for (final g in s.todayGroups)
        if (g.id != next?.group.id) g,
    ];
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 20),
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
          _CollectedCard(
            key: const Key('hero:collected'),
            caption: 'تحصيل ${monthLabelAr(s.today!.substring(0, 7))}',
            collected: s.collectedThisMonth,
            month: s.month,
            onTap: () => onOpen(kHomeInvoicesRoute),
          )
        else if (s.groupsVisible)
          MdStatCard(
            key: const Key('hero:groups'),
            caption: 'مجموعات النهارده',
            value: '${s.todayGroups.length}',
          ),
        if (next != null) ...[
          const SizedBox(height: MdSpace.s3),
          _NextSessionCard(
            key: Key('group:${next.group.id}'),
            session: next,
            canMark: context.can(kScanPermission),
            onOpen: () => onOpen(groupRoute(next.group)),
          ),
        ],
        _Shortcuts(onOpen: onOpen),
        if (tiles.isNotEmpty) ...[
          const SizedBox(height: MdSpace.s4),
          MdListGroup(children: tiles),
        ],
        if (s.groupsVisible) ...[
          const SizedBox(height: MdSpace.s5),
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
              icon: Icons.event_available_outlined,
              section: MdSection.attendance,
              title: 'مفيش مجموعات النهارده',
            )
          else if (others.isEmpty)
            Text(
              'مفيش حصص تانية النهارده.',
              style: MdType.bodyS.copyWith(color: c.textMuted),
            )
          else
            MdListGroup(
              children: [
                for (final g in others)
                  _GroupRow(
                    key: Key('group:${g.id}'),
                    group: g,
                    day: weekdayKeyOf(s.today!),
                    onTap: () => onOpen(groupRoute(g)),
                  ),
              ],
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

/// The month's collection: the total, how much of the month it is, and what is
/// still out. When a payment lands the total rolls up and says by how much.
class _CollectedCard extends StatefulWidget {
  const _CollectedCard({
    super.key,
    required this.caption,
    required this.collected,
    required this.month,
    required this.onTap,
  });

  final String caption;
  final Money? collected;
  final MonthMoney? month;
  final VoidCallback onTap;

  @override
  State<_CollectedCard> createState() => _CollectedCardState();
}

class _CollectedCardState extends State<_CollectedCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _plus;
  Money? _gain;

  @override
  void initState() {
    super.initState();
    _plus = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
      value: 1,
    );
  }

  @override
  void didUpdateWidget(_CollectedCard old) {
    super.didUpdateWidget(old);
    final was = old.collected, now = widget.collected;
    if (was == null || now == null || old.caption != widget.caption) return;
    if (now.piastres <= was.piastres) return;
    _gain = Money(now.piastres - was.piastres);
    if (!mdReduceMotion(context)) _plus.forward(from: 0);
  }

  @override
  void dispose() {
    _plus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final m = widget.month;
    final left = m == null ? 0 : m.partialLeft.piastres + m.unpaidLeft.piastres;
    final total = (m?.collected.piastres ?? 0) + left;
    final percent = total == 0 ? null : 100 * m!.collected.piastres ~/ total;
    return MdCard(
      padding: EdgeInsetsDirectional.zero,
      onTap: widget.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.caption,
                        style: MdType.bodyS.copyWith(
                          color: c.textMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (percent != null)
                      MdPill(label: '$percent%', tone: MdPillTone.soft),
                  ],
                ),
                Row(
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: MdRollingText(
                          widget.collected == null
                              ? '—'
                              : egp(widget.collected!),
                          style: MdType.displayL.copyWith(color: c.text),
                        ),
                      ),
                    ),
                    if (_gain != null) ...[
                      const SizedBox(width: MdSpace.s2),
                      _GainChip(gain: _gain!, animation: _plus),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                MdStackedBar(
                  semanticsLabel: percent == null
                      ? null
                      : 'المحصَّل $percent% من الشهر',
                  segments: [
                    (value: m?.collected.piastres ?? 0, color: c.ok),
                    (value: m?.partialLeft.piastres ?? 0, color: c.cautionFill),
                    (value: m?.unpaidLeft.piastres ?? 0, color: c.warnFill),
                  ],
                ),
              ],
            ),
          ),
          if (m != null && left > 0) ...[
            Divider(color: c.hairline, height: 1),
            IntrinsicHeight(
              child: Row(
                children: [
                  _Left(
                    label: 'مسدد جزئيًا',
                    count: m.partialCount,
                    left: m.partialLeft,
                    dot: c.cautionFill,
                  ),
                  VerticalDivider(color: c.hairline, width: 1),
                  _Left(
                    label: 'غير مسدد',
                    count: m.unpaidCount,
                    left: m.unpaidLeft,
                    dot: c.warnFill,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GainChip extends StatelessWidget {
  const _GainChip({required this.gain, required this.animation});

  final Money gain;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = animation.value;
        if (t >= 1) return const SizedBox.shrink();
        final pop = const Interval(
          0,
          0.16,
          curve: Curves.easeOutBack,
        ).transform(t);
        final fade = 1 - const Interval(0.85, 1).transform(t);
        return Opacity(
          opacity: fade,
          child: Transform.scale(scale: pop, child: child),
        );
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.primary,
          borderRadius: BorderRadius.circular(MdRadius.sm),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: 9,
            vertical: 2,
          ),
          child: Text(
            '+${gain.display()}',
            textDirection: TextDirection.ltr,
            style: MdType.bodyS.copyWith(
              color: c.onPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _Left extends StatelessWidget {
  const _Left({
    required this.label,
    required this.count,
    required this.left,
    required this.dot,
  });

  final String label;
  final int count;
  final Money left;
  final Color dot;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 9, 8, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: dot,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    '$label ($count)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MdType.caption.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'باقي ${egp(left)}',
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `بعد 20 دقيقة`, `بعد ساعة`, `بعد 3 ساعات`, or `شغّالة دلوقتي`.
String startsInLabel(int minutes) {
  if (minutes <= 0) return 'شغّالة دلوقتي';
  if (minutes < 60) {
    return minutes >= 3 && minutes <= 10
        ? 'بعد $minutes دقائق'
        : 'بعد $minutes دقيقة';
  }
  final h = (minutes / 60).round();
  return switch (h) {
    1 => 'بعد ساعة',
    2 => 'بعد ساعتين',
    <= 10 => 'بعد $h ساعات',
    _ => 'بعد $h ساعة',
  };
}

/// The next class, solid in its group's colour. It opens into the attendance
/// page of that group.
class _NextSessionCard extends StatelessWidget {
  const _NextSessionCard({
    super.key,
    required this.session,
    required this.canMark,
    required this.onOpen,
  });

  final NextSession session;
  final bool canMark;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final g = session.group;
    final hue = groupAccent(g.color, g.id);
    void open() => mdGrowInto(context, color: hue.color, open: onOpen);
    final facts = [
      (Icons.schedule_rounded, timeLabelAr(session.time)),
      if ((session.location ?? '').isNotEmpty)
        (Icons.place_outlined, session.location!)
      else if (g.isOnline)
        (Icons.videocam_outlined, 'أونلاين'),
    ];
    return MdCard(
      fill: hue.color,
      onFill: hue.on,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 16),
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  session.startsIn > 0 ? 'الحصة الجاية' : 'الحصة الحالية',
                  style: MdType.bodyS.copyWith(color: hue.on),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: MdPalette.ink.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(MdRadius.sm),
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Text(
                    startsInLabel(session.startsIn),
                    style: MdType.label.copyWith(
                      color: hue.on,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            g.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MdType.titleL.copyWith(color: hue.on),
          ),
          const SizedBox(height: 3),
          Wrap(
            spacing: 14,
            children: [
              for (final (icon, text) in facts)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: hue.on),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MdType.bodyS.copyWith(color: hue.on),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (canMark) ...[
            const SizedBox(height: 13),
            ExcludeSemantics(
              child: Container(
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: hue.on,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  session.taken == true ? 'تعديل الحضور' : 'تسجيل الحضور',
                  style: MdType.bodyStrong.copyWith(color: hue.color),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The four things a teacher does most, one tap away. Each needs its
/// permission; none allowed, no row.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.onOpen});

  final void Function(String route) onOpen;

  @override
  Widget build(BuildContext context) {
    final items = [
      if (context.can(kScanPermission))
        (
          'مسح كارت',
          Icons.qr_code_scanner_rounded,
          MdSection.attendance,
          kAttendanceScanRoute,
        ),
      if (context.can('collect_payments') && context.can('view_invoices'))
        (
          'تحصيل دفعة',
          Icons.payments_outlined,
          MdSection.money,
          kHomeUnpaidRoute,
        ),
      if (context.can(kViewExams))
        ('امتحان', Icons.quiz_outlined, MdSection.exam, '/more/exams'),
      if (context.can(kWhatsAppPermission))
        ('رسالة', Icons.chat_outlined, MdSection.message, kWhatsAppRoute),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: MdSpace.s4),
      child: Row(
        children: [
          for (final (label, icon, section, route) in items)
            Expanded(
              child: Semantics(
                button: true,
                child: InkWell(
                  key: Key('quick:$route'),
                  borderRadius: BorderRadius.circular(MdRadius.lg),
                  onTap: () => onOpen(route),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.symmetric(vertical: 2),
                    child: Column(
                      children: [
                        MdIconTile(icon, section: section, size: 52),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MdType.caption.copyWith(
                            color: MdColors.of(context).text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.title,
    this.subtitle,
    required this.count,
    this.failed = false,
    required this.icon,
    required this.section,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final int? count;
  final bool failed;
  final IconData icon;
  final MdSection section;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MdListRow(
    title: title,
    subtitle: subtitle,
    leading: MdIconTile(icon, section: section, size: 40),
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
    final place = items.isEmpty ? '' : items.first.location ?? '';
    final parts = [
      if (place.isNotEmpty) place,
      if (group.isOnline) 'أونلاين',
      EgyptDefaults.grades[group.gradeYear] ?? group.gradeYear,
    ];
    final hue = groupAccent(group.color, group.id);
    return MdListRow(
      title: group.name,
      subtitle: parts.join('، '),
      leading: MdColorTile(
        items.isEmpty ? '—' : timeLabelAr(items.first.time),
        color: hue.color,
        on: hue.on,
        width: 62,
        height: 42,
      ),
      onTap: onTap,
    );
  }
}

/// The app bar's title on the home tab: who is signed in and what day it is.
class HomeTitle extends StatelessWidget {
  const HomeTitle({super.key, required this.name, required this.today});

  final String name;

  /// `YYYY-MM-DD` in the teacher's timezone.
  final String today;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Row(
      children: [
        MdAvatar(name: name, size: 42),
        const SizedBox(width: MdSpace.s3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MdType.titleM.copyWith(color: c.text),
              ),
              Text(
                dayLabelAr(today),
                style: MdType.caption.copyWith(color: c.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
