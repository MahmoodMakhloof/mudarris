import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../core/quick_tiles.dart';
import '../../core/time_label.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/billing_repository.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/registrations_repository.dart';
import '../attendance/attendance_routes.dart';
import '../auth/auth_cubit.dart';
import '../classes/class_log.dart';
import '../classes/class_plan.dart';
import '../exams/exam_routes.dart';
import '../followup/follow_up_page.dart' show kFollowUpRoute;
import '../money/money_labels.dart';
import '../money/money_routes.dart';
import '../money/receipt_share.dart' show LinkLauncher;
import '../registrations/registrations_routes.dart';
import '../subscription/billing_banner.dart';
import '../subscription/subscription_routes.dart';
import '../whatsapp/whatsapp_routes.dart';
import 'home_cubit.dart';

const kHomeAttendanceRoute = '/more/attendance';
const kHomeUnpaidRoute = '/more/unpaid';
const kHomeInvoicesRoute = '/accounts';
const kHomeGroupsRoute = '/groups';

/// The signed-in home, built like the website's first page: the next class as a band in its group's colour with the hour
/// in figures, the day's classes as a strip of blocks, shortcuts, the month's collection on the money band (only for a
/// user who may see it), and the things waiting for the teacher. Everything opens its feature screen through [onOpen] and
/// is gated by its view permission; a hidden figure is not built at all.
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
    this.followUp,
    this.classes,
    this.bank,
    this.launch,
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

  /// The attention list; no line about it without it.
  final FollowUpAccess? followUp;

  /// What classes were about, and the ones not as the timetable says; without it the day is the timetable's.
  final ClassesAccess? classes;
  final QuestionBankAccess? bank;
  final LinkLauncher? launch;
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
            followUp: widget.followUp,
            classes: widget.classes,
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
            ? _HomeBody(
                state: s,
                onOpen: widget.onOpen,
                onWrite: widget.classes == null || !context.can(kLogClass)
                    ? null
                    : (g) => writeClassLog(
                        context,
                        classes: widget.classes!,
                        group: g,
                        date: s.today!,
                        bank: widget.bank,
                        launch: widget.launch,
                      ),
                onPlan: widget.classes == null || !context.can(kPlanClass)
                    ? null
                    : (n) => changeClass(
                        context,
                        classes: widget.classes!,
                        groups: widget.groups,
                        group: n.group,
                        date: n.change?.date ?? s.today!,
                        time: n.time,
                        change: n.change,
                        launch: widget.launch,
                      ),
              )
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

class _HomeBody extends StatelessWidget {
  const _HomeBody({
    required this.state,
    required this.onOpen,
    required this.onWrite,
    required this.onPlan,
  });

  final HomeState state;
  final void Function(String route) onOpen;

  /// Writes what today's class of a group was about; null for whoever may not.
  final void Function(GroupRow group)? onWrite;

  /// Cancels or moves the next class; null for whoever may not.
  final void Function(NextSession next)? onPlan;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final c = MdColors.of(context);
    final seesAttendance = context.can('view_attendance');
    String groupRoute(GroupRow g) =>
        seesAttendance ? attendanceRouteFor(g.id) : kHomeGroupsRoute;
    final tiles = <Widget>[
      if (s.showFollowUps)
        _Tile(
          key: const Key('tile:followUps'),
          title: 'محتاجين متابعة',
          subtitle: (s.followUps ?? 0) > 0 ? 'غياب، درجات، واجب، فلوس' : null,
          count: s.followUps,
          icon: Icons.favorite_border_rounded,
          section: MdSection.people,
          onTap: () => onOpen(kFollowUpRoute),
        ),
      if (s.showUnpaid)
        _Tile(
          key: const Key('tile:unpaid'),
          title: 'فواتير لسه ماتدفعتش',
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
          title: 'دفعات للمراجعة',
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
          title: 'حصص حضورها لسه',
          count: s.missingAttendance,
          failed: s.loadFailed,
          icon: Icons.fact_check_outlined,
          section: MdSection.attendance,
          onTap: () => onOpen(kHomeAttendanceRoute),
        ),
      if ((s.unwritten ?? 0) > 0)
        _Tile(
          key: const Key('tile:unwritten'),
          title: 'حصص لسه ماكتبتش اتشرح فيها إيه',
          count: s.unwritten,
          icon: Icons.menu_book_outlined,
          section: MdSection.homework,
          onTap: () => onOpen(kHomeAttendanceRoute),
        ),
    ];
    final next = s.groupsVisible ? s.next : null;
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        ..._billingStrip(s, onOpen),
        if (next != null)
          _NextSession(
            key: Key('group:${next.group.id}'),
            session: next,
            canMark: context.can(kScanPermission),
            onOpen: () => onOpen(groupRoute(next.group)),
            onWrite: onWrite == null ? null : () => onWrite!(next.group),
            onPlan: onPlan == null ? null : () => onPlan!(next),
          )
        else if (s.groupsVisible)
          _NoClassLeft(hadSome: s.classes.isNotEmpty),
        if (s.groupsVisible && s.classes.length > (next == null ? 0 : 1))
          MdStrip(
            items: [
              for (final x in s.classes)
                _block(x, onTap: () => onOpen(groupRoute(x.group))),
            ],
          ),
        if (s.loadFailed)
          Padding(
            key: const Key('homeLoadError'),
            padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'فيه أرقام مقدرناش نحمّلها.',
                    style: MdType.bodyStrong.copyWith(color: c.warn),
                  ),
                ),
                TextButton(
                  key: const Key('retryHome'),
                  onPressed: () => context.read<HomeCubit>().retry(),
                  child: const Text('جرّب تاني'),
                ),
              ],
            ),
          ),
        const AppUpdateNotice(
          padding: EdgeInsetsDirectional.fromSTEB(16, 14, 16, 0),
        ),
        _Shortcuts(onOpen: onOpen),
        if (s.showCollected)
          _Collected(
            key: const Key('hero:collected'),
            caption: 'تحصيل ${monthLabelAr(s.today!.substring(0, 7))}',
            collected: s.collectedThisMonth,
            month: s.month,
            onTap: () => onOpen(kHomeInvoicesRoute),
          ),
        if (tiles.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 18, 16, 0),
            child: MdListGroup(children: tiles),
          ),
      ],
    );
  }

  /// One class of the day. The next one is underlined; it has its own band above.
  MdStripItem _block(DayClass x, {required VoidCallback onTap}) {
    final g = x.group, time = x.held.time;
    final hue = groupAccent(g.color, g.id);
    final isNext = state.next?.group.id == g.id && state.next?.time == time;
    // A group can have two classes in a day: the first one has the plain name.
    final again = state.classes
        .takeWhile((c) => c != x)
        .any((c) => c.group.id == g.id);
    return MdStripItem(
      key: Key('${isNext ? 'strip' : 'group'}:${g.id}${again ? ':$time' : ''}'),
      top: clockOf(time),
      label: g.name,
      color: hue.color,
      on: hue.on,
      current: isNext,
      onTap: onTap,
    );
  }
}

/// The band when no class is on or left: a free day in the brand's green, or a day that is done in ink, as at the end of
/// the website's day.
class _NoClassLeft extends StatelessWidget {
  const _NoClassLeft({required this.hadSome});

  final bool hadSome;

  @override
  Widget build(BuildContext context) => MdBand(
    key: const Key('noClassLeft'),
    section: hadSome ? MdSection.info : MdSection.home,
    padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 22),
    child: Builder(
      builder: (context) => Text(
        hadSome ? 'حصص النهارده خلصت' : 'مفيش حصص النهارده',
        style: MdType.displayL.copyWith(color: MdColors.of(context).text),
      ),
    ),
  );
}

/// The billing banner, a strip under the header, and the onboarding checklist on the header's green. Pay buttons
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
    ?banner,
    if (o != null && !o.complete && o.items.isNotEmpty)
      MdBand(
        // The strip above it is dark: the card stands free of it.
        padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 20),
        child: OnboardingChecklistCard(
          onboarding: o,
          onOpen: (key) => onOpen(milestoneRoute(key)),
        ),
      ),
  ];
}

/// The month's collection: the total, how much of the month it is, and what is
/// still out. When a payment lands the total rolls up and says by how much.
class _Collected extends StatefulWidget {
  const _Collected({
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
  State<_Collected> createState() => _CollectedState();
}

class _CollectedState extends State<_Collected>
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
  void didUpdateWidget(_Collected old) {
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
    final on = MdSection.money.on;
    final m = widget.month;
    final left = m == null ? 0 : m.partialLeft.piastres + m.unpaidLeft.piastres;
    final total = (m?.collected.piastres ?? 0) + left;
    final percent = total == 0 ? null : 100 * m!.collected.piastres ~/ total;
    return MdBand(
      section: MdSection.money,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 20),
      onTap: widget.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.caption,
                  style: MdType.bodyStrong.copyWith(color: on),
                ),
              ),
              if (percent != null)
                Text('$percent%', style: MdType.titleL.copyWith(color: on)),
            ],
          ),
          Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: MdRollingText(
                    widget.collected == null ? '—' : egp(widget.collected!),
                    smallUnit: true,
                    style: MdType.hero.copyWith(color: on),
                  ),
                ),
              ),
              if (_gain != null) ...[
                const SizedBox(width: MdSpace.s2),
                _GainChip(gain: _gain!, animation: _plus),
              ],
            ],
          ),
          const SizedBox(height: 10),
          MdCard(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MdStackedBar(
                  height: 16,
                  semanticsLabel: percent == null
                      ? null
                      : 'المحصَّل $percent% من الشهر',
                  segments: [
                    (value: m?.collected.piastres ?? 0, color: c.ok),
                    (value: m?.partialLeft.piastres ?? 0, color: c.cautionFill),
                    (value: m?.unpaidLeft.piastres ?? 0, color: c.warnFill),
                  ],
                ),
                if (m != null && left > 0) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _Left(
                        label: 'مسدد جزئيًا',
                        count: m.partialCount,
                        left: m.partialLeft,
                        dot: c.cautionFill,
                      ),
                      const SizedBox(width: 12),
                      _Left(
                        label: 'غير مسدد',
                        count: m.unpaidCount,
                        left: m.unpaidLeft,
                        dot: c.warnFill,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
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
          color: c.paper.primary,
          borderRadius: BorderRadius.circular(MdRadius.md),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: 11,
            vertical: 4,
          ),
          child: Text(
            '+${gain.display()}',
            textDirection: TextDirection.ltr,
            style: MdType.bodyStrong.copyWith(
              color: c.paper.onPrimary,
              fontWeight: FontWeight.w800,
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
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
              style: MdType.titleM.copyWith(color: c.text),
            ),
          ),
        ],
      ),
    );
  }
}

/// `بعد 20 دقيقة`, `بعد ساعة`, `بعد 3 ساعات`, or `شغّالة دلوقتي`.
String startsInLabel(int minutes) {
  if (minutes <= 0) return 'شغّالة دلوقتي';
  if (minutes < 60) {
    return minutes >= 3 && minutes <= 10
        ? 'بعد $minutes دقايق'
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

/// The next class: a band in its group's colour with the hour in figures. It opens into the attendance page of that
/// group.
class _NextSession extends StatelessWidget {
  const _NextSession({
    super.key,
    required this.session,
    required this.canMark,
    required this.onOpen,
    required this.onWrite,
    required this.onPlan,
  });

  final NextSession session;
  final bool canMark;
  final VoidCallback onOpen;
  final VoidCallback? onWrite;
  final VoidCallback? onPlan;

  @override
  Widget build(BuildContext context) {
    final g = session.group;
    final hue = groupAccent(g.color, g.id);
    void open() => mdGrowInto(context, color: hue.color, open: onOpen);
    final place = (session.location ?? '').isNotEmpty
        ? session.location
        : g.isOnline
        ? 'أونلاين'
        : null;
    // Marked, and on: what is left to do is to write what it is about.
    final write =
        session.startsIn <= 0 &&
            session.taken == true &&
            !session.logged &&
            onWrite != null
        ? onWrite
        : null;
    final change = session.change;
    final notes = [
      if (change?.plan == ClassPlan.extra) 'حصة زيادة',
      if (change?.plan == ClassPlan.moved && change!.date != change.newDate)
        'بدل حصة ${dayLabelAr(change.date)}',
      ?place,
      if (session.stoppedAt != null) 'وقفنا عند: ${session.stoppedAt}',
      if (session.homework != null)
        'الواجب: ${session.homework!.split('\n').first}',
    ];
    return MdUnroll(
      child: MdBand(
        color: hue.color,
        on: hue.on,
        padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 18),
        onTap: open,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    session.startsIn > 0 ? 'الحصة الجاية' : 'الحصة الحالية',
                    style: MdType.titleM.copyWith(color: hue.on),
                  ),
                ),
                MdPill(
                  label: startsInLabel(session.startsIn),
                  tone: MdPillTone.soft,
                ),
                // Once somebody is marked it is held: too late to cancel it.
                if (onPlan != null && session.taken != true) ...[
                  const SizedBox(width: 8),
                  MdHeaderButton(
                    key: const Key('planNext'),
                    tooltip: 'الغي الحصة أو انقلها',
                    icon: Icons.edit_calendar_outlined,
                    onTap: onPlan,
                  ),
                ],
              ],
            ),
            MdClock(clockOf(session.time), part: dayPartAr(session.time)),
            const SizedBox(height: 4),
            Text(
              g.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MdType.headline.copyWith(color: hue.on),
            ),
            for (final n in notes)
              Text(
                n,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MdType.bodyL.copyWith(color: hue.on),
              ),
            if (write != null) ...[
              const SizedBox(height: 14),
              MdButton(
                key: const Key('writeNext'),
                label: 'اتشرح إيه؟ والواجب إيه؟',
                icon: Icons.menu_book_outlined,
                expand: true,
                onPressed: write,
              ),
            ] else if (canMark) ...[
              const SizedBox(height: 14),
              ExcludeSemantics(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 54),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: hue.on,
                    borderRadius: BorderRadius.circular(MdRadius.lg),
                  ),
                  child: Text(
                    session.taken == true ? 'تعديل الحضور' : 'تسجيل الحضور',
                    style: MdType.titleM.copyWith(color: hue.color),
                  ),
                ),
              ),
            ],
          ],
        ),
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
  Widget build(BuildContext context) => QuickTiles([
    for (final (label, icon, section, route) in [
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
    ])
      (
        key: Key('quick:$route'),
        label: label,
        icon: icon,
        section: section,
        onTap: () => onOpen(route),
      ),
  ]);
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
    leading: MdIconTile(icon, section: section, size: 46),
    trailing: MdPill(
      label: count == null ? (failed ? '—' : '…') : '$count',
      tone: (count ?? 0) == 0 ? MdPillTone.neutral : MdPillTone.warn,
    ),
    onTap: onTap,
  );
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
        MdAvatar(
          name: name,
          size: 46,
          solid: true,
          color: MdSection.home.color,
        ),
        const SizedBox(width: MdSpace.s3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MdType.titleL.copyWith(color: c.text, height: 1.3),
              ),
              Text(
                dayLabelAr(today),
                style: MdType.bodyS.copyWith(color: c.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
