import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/billing_repository.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/registrations_repository.dart';
import '../classes/class_words.dart';
import '../followup/follow_up_page.dart' show concernsFor, loadFollowUps;
import '../subscription/billing_labels.dart';

/// How this month's invoices split: what is in, and what is still out.
typedef MonthMoney = ({
  Money collected,
  int partialCount,
  Money partialLeft,
  int unpaidCount,
  Money unpaidLeft,
});

/// One class of the day, as it is held.
typedef DayClass = ({GroupRow group, HeldClass held});

/// The class that is on now or comes next today.
typedef NextSession = ({
  GroupRow group,
  String time,
  String? location,

  /// Minutes until it starts; negative once it has started.
  int startsIn,

  /// A mark was already made today (null while loading or without permission).
  bool? taken,

  /// Why it is not in the timetable; null when it is.
  ClassChange? change,

  /// The last thing taught to the group, and the homework it owes.
  String? stoppedAt,
  String? homework,

  /// Something is written about it already.
  bool logged,
});

const _kViewGroups = 'view_groups';
const _kViewStudents = 'view_students';

/// The home screen's numbers. A figure the user may not see is `null` (and its
/// tile is hidden); there is no zero stand-in.
class HomeState {
  const HomeState({
    this.loaded = false,
    this.today,
    this.groupsVisible = false,
    this.classes = const [],
    this.collectedThisMonth,
    this.month,
    this.next,
    this.unpaidCount,
    this.openConflicts,
    this.pendingRegistrations,
    this.missingAttendance,
    this.unwritten,
    this.followUps,
    this.overdueCount,
    this.showCollected = false,
    this.showUnpaid = false,
    this.showConflicts = false,
    this.showRegistrations = false,
    this.showAttendance = false,
    this.showFollowUps = false,
    this.loadFailed = false,
    this.billing,
    this.trialDaysLeft,
    this.onboarding,
    this.isOwner = false,
  });

  /// The cached plan and status (null before the first pull or without a session).
  final BillingSummary? billing;

  /// Cairo calendar days until a trial ends; null when not on a trial.
  final int? trialDaysLeft;

  /// The onboarding milestones (owner only; null until loaded, offline or failed).
  final Onboarding? onboarding;

  /// The signed-in user is the account owner (the only one who may pay).
  final bool isOwner;

  /// A feed errored; the figures that depend on it stay null.
  final bool loadFailed;

  /// The user may see this figure. With a null value it is still loading (a
  /// placeholder keeps the layout still); without it the tile is not built.
  final bool showCollected;
  final bool showUnpaid;
  final bool showConflicts;
  final bool showRegistrations;
  final bool showAttendance;
  final bool showFollowUps;

  /// Of [unpaidCount], the invoices truly past their due date plus grace.
  final int? overdueCount;

  /// False until the tenant's today is known.
  final bool loaded;

  /// `YYYY-MM-DD` in the tenant timezone.
  final String? today;

  /// The user holds `view_groups` (the groups-today list is shown).
  final bool groupsVisible;

  /// The classes held today (tenant timezone), by their hour.
  final List<DayClass> classes;

  /// The groups that have one, each once.
  List<GroupRow> get todayGroups =>
      {for (final c in classes) c.group.id: c.group}.values.toList();

  /// Display basis (P3-HOMEBASIS): confirmed plus this device's pending
  /// payments, of this tenant month's non-cancelled invoices, exactly as the
  /// money screens add them. Needs BOTH `view_invoices` and `view_payments`
  /// (P3-26h); null when hidden or still loading.
  final Money? collectedThisMonth;

  /// The same invoices as [collectedThisMonth], split by state.
  final MonthMoney? month;

  /// Null when no class is on or left today.
  final NextSession? next;

  /// Invoices with something still owed (needs `view_invoices`).
  final int? unpaidCount;

  /// Open money conflicts (needs `view_invoices` and `view_payments`, the pair
  /// its page is held to).
  final int? openConflicts;

  /// Public sign-ups waiting (needs `view_students`).
  final int? pendingRegistrations;

  /// Students who need a word with the family (needs `view_students`, and for each reason its own permission).
  final int? followUps;

  /// Groups with a session today that has already started (tenant time) and no
  /// attendance row for today (needs `view_attendance` and `view_groups`).
  final int? missingAttendance;

  /// Classes of today that are over, with nothing written about them. Null for a teacher who does not write, and for
  /// whoever may not.
  final int? unwritten;
}

/// Computes the home figures from the local feed repositories and keeps them
/// current: every source is a live stream, so a synced page re-emits the state.
/// Every figure is gated by its matching view permission (fail closed).
class HomeCubit extends Cubit<HomeState> {
  HomeCubit({
    required PermissionSet permissions,
    required GroupsAccess groups,
    required MoneyAccess money,
    required AttendanceAccess attendance,
    required RegistrationsAccess registrations,
    ProfileAccess? profile,
    BillingSummaryAccess? billingSummary,
    BillingAccess? billing,
    FollowUpAccess? followUp,
    ClassesAccess? classes,
    bool isOwner = false,
    DateTime Function()? now,
  }) : _perms = permissions,
       _followUp = followUp,
       _classes = classes,
       _billingSummary = billingSummary,
       _billing = billing,
       _isOwner = isOwner,
       _groupsAccess = groups,
       _money = money,
       _attendance = attendance,
       _registrations = registrations,
       _profile = profile,
       _now = now ?? DateTime.now,
       super(const HomeState()) {
    _start();
  }

  final PermissionSet _perms;
  final GroupsAccess _groupsAccess;
  final MoneyAccess _money;
  final AttendanceAccess _attendance;
  final RegistrationsAccess _registrations;
  final ProfileAccess? _profile;
  final BillingSummaryAccess? _billingSummary;
  final BillingAccess? _billing;
  final FollowUpAccess? _followUp;
  final ClassesAccess? _classes;
  final bool _isOwner;
  final DateTime Function() _now;
  BillingSummary? _summary;
  Onboarding? _onboarding;

  /// Whether there is anything to subscribe to yet (null: the server never said).
  bool? _paymentsOpen;

  late final bool _seeGroups = _perms.has(_kViewGroups);
  late final bool _seeInvoices = _perms.has(kViewInvoices);
  late final bool _seeMoney = _seeInvoices && _perms.has(kViewPayments);
  late final bool _seeStudents = _perms.has(_kViewStudents);
  late final bool _seeAttendance = _seeGroups && _perms.has('view_attendance');

  final _subs = <StreamSubscription<Object?>>[];
  final _dayScoped = <StreamSubscription<Object?>>[];

  String? _today;
  String _zone = EgyptDefaults.timezone;
  bool _groupsLoaded = false;
  int? _overdue;
  List<GroupRow> _allGroups = const [];
  Money? _collected;
  MonthMoney? _month;
  int? _unpaid;
  int? _conflicts;
  int? _registrationCount;
  final _sessionRows = <String, int>{};

  /// The changes of plan that touch today or later, and what was written in the last two months.
  List<ClassDayEntry> _changes = const [];
  List<ClassDayEntry> _logs = const [];

  Future<String> _readZone() async {
    var zone = EgyptDefaults.timezone;
    try {
      final row = await _profile?.watch().first;
      if (row != null) zone = row.timezone;
    } on Object {
      // No profile yet: the Egyptian default, never the device's zone.
    }
    return zone;
  }

  static void _cancel(StreamSubscription<Object?> s) {
    unawaited(s.cancel().catchError((Object _) {}));
  }

  Future<void> _start() async {
    _zone = await _readZone();
    _today = tenantToday(_zone, now: _now());
    if (isClosed) return;
    if (_seeGroups) {
      _listen(_groupsAccess.watchAll(), (list) {
        _groupsLoaded = true;
        _allGroups = [
          for (final e in list)
            if (e.group.status == GroupStatus.active) e.group,
        ];
        _watchSessions();
        _publish();
      });
    }
    if (_seeInvoices) {
      _listen(
        _money.watchInvoices(
          statuses: {InvoiceStatus.pending, InvoiceStatus.partial},
        ),
        (list) {
          final owing = [
            for (final v in list)
              if (v.displayRemaining.piastres > 0) v,
          ];
          _unpaid = owing.length;
          _overdue = owing.where((v) => v.overdue).length;
          _countFollowUps();
          _publish();
        },
      );
    }
    if (_seeMoney) {
      _listen(_money.watchConflicts(), (list) {
        _conflicts = list.length;
        _publish();
      });
    }
    if (_seeStudents) {
      _listen(_registrations.watch(), (list) {
        _registrationCount = list.length;
        _publish();
      });
    }
    final summary = _billingSummary;
    if (summary != null) {
      try {
        _paymentsOpen = await summary.paymentsOpen();
      } on Object {
        // Not known, as before the first answer.
      }
      if (isClosed) return;
      _listen(summary.watch(), (s) {
        _summary = s;
        _publish();
      });
    }
    unawaited(_loadOnboarding());
    _watchDay();
    if (_seeStudents && _followUp != null) {
      _listen(_followUp.changes, (_) => _countFollowUps());
      _countFollowUps();
    }
    _publish();
  }

  int? _followUps;
  Timer? _counting;

  /// Counted a moment after the last change: a roll call marks a whole class in a minute.
  void _countFollowUps() {
    final followUp = _followUp;
    if (!_seeStudents || followUp == null) return;
    _counting?.cancel();
    _counting = Timer(const Duration(milliseconds: 700), () async {
      try {
        final list = await loadFollowUps(
          followUp: followUp,
          today: _today!,
          concerns: concernsFor(_perms.has),
          money: _money,
        );
        if (isClosed) return;
        _followUps = list.length;
        _publish();
      } on Object {
        // The page itself says what is wrong; here it is only a count.
      }
    });
  }

  /// Owner only, online only: a failure just leaves the card out, and the trial's days as they were.
  Future<void> _loadOnboarding() async {
    final billing = _billing;
    if (!_isOwner || billing == null) return;
    try {
      final o = await billing.onboarding();
      if (isClosed) return;
      _onboarding = o;
      _paymentsOpen = o.paymentsOpen;
      _publish();
      await _billingSummary?.keepPaymentsOpen(o.paymentsOpen);
    } on Object {
      // Offline or refused: no card.
    }
  }

  void _listen<T>(Stream<T> s, void Function(T) onData) {
    _subs.add(s.listen(onData, onError: _fail));
  }

  bool _failed = false;

  void _fail(Object _) {
    _failed = true;
    _publish();
  }

  /// Starts over after a feed error.
  Future<void> retry() async {
    _failed = false;
    [..._subs, ..._dayScoped, ..._sessionSubs].forEach(_cancel);
    _subs.clear();
    _dayScoped.clear();
    _sessionSubs.clear();
    _sessionKey = '';
    _groupsLoaded = false;
    _sessionRows.clear();
    _overdue = null;
    _unpaid = null;
    _conflicts = null;
    _registrationCount = null;
    _collected = null;
    _month = null;
    _summary = null;
    await _start();
  }

  /// The subscriptions that depend on today's date.
  void _watchDay() {
    _dayScoped.forEach(_cancel);
    _dayScoped.clear();
    _collected = null;
    _month = null;
    if (_seeMoney) {
      final month = _today!.substring(0, 7);
      _dayScoped.add(
        _money.watchInvoices(month: month).listen((list) {
          var sum = Money.zero, partialLeft = Money.zero;
          var unpaidLeft = Money.zero;
          var partial = 0, unpaid = 0;
          for (final v in list) {
            if (v.row.status == InvoiceStatus.cancelled) continue;
            sum = sum + v.displayCollected;
            if (v.displayRemaining.piastres <= 0) continue;
            if (v.displayCollected.piastres > 0) {
              partial++;
              partialLeft = partialLeft + v.displayRemaining;
            } else {
              unpaid++;
              unpaidLeft = unpaidLeft + v.displayRemaining;
            }
          }
          _collected = sum;
          _month = (
            collected: sum,
            partialCount: partial,
            partialLeft: partialLeft,
            unpaidCount: unpaid,
            unpaidLeft: unpaidLeft,
          );
          _publish();
        }, onError: _fail),
      );
    }
    final classes = _classes;
    if (_seeGroups && classes != null) {
      _changes = const [];
      _logs = const [];
      _dayScoped
        ..add(
          classes.watchChanges(_today!).listen((l) {
            _changes = l;
            _watchSessions();
            _publish();
          }, onError: _fail),
        )
        ..add(
          classes.watchLogs(addDays(_today!, -60), _today!).listen((l) {
            _logs = l;
            _publish();
          }, onError: _fail),
        );
    }
    _watchSessions();
  }

  /// The classes held today, by their hour.
  List<DayClass> get _dayClasses => [
    for (final g in _allGroups)
      for (final h in classesOn(
        _today!,
        weekOf(g),
        changesOf(_changes.where((e) => e.row.groupId == g.id)),
      ))
        (group: g, held: h),
  ]..sort((a, b) => a.held.time.compareTo(b.held.time));

  final _sessionSubs = <StreamSubscription<Object?>>[];
  String _sessionKey = '';

  void _watchSessions() {
    if (!_seeAttendance || _today == null) return;
    final groups = {for (final c in _dayClasses) c.group.id};
    final key = '$_today|${groups.join(',')}';
    if (key == _sessionKey) return;
    _sessionKey = key;
    _sessionSubs.forEach(_cancel);
    _sessionSubs.clear();
    _sessionRows.clear();
    for (final id in groups) {
      _sessionSubs.add(
        _attendance.watchSession(id, _today!).listen((rows) {
          _sessionRows[id] = rows.length;
          _countFollowUps();
          _publish();
        }, onError: _fail),
      );
    }
  }

  /// Re-reads the tenant's today (midnight can pass while the app is open) and
  /// moves every day-scoped figure to the new day.
  Future<void> refresh() async {
    final String zone;
    try {
      zone = await _readZone();
    } on Object {
      return;
    }
    if (isClosed) return;
    _zone = zone;
    final t = tenantToday(zone, now: _now());
    if (t != _today) {
      _today = t;
      _watchDay();
    }
    // A session may have started since the last emission.
    _publish();
    _countFollowUps();
    unawaited(_loadOnboarding());
  }

  void _publish() {
    if (isClosed || _today == null) return;
    final today = _dayClasses;
    final minutes = tenantMinutesOfDay(_zone, now: _now());
    // Attendance is one set of rows per group and date, so a group with
    // several started classes is missing at most once.
    final started = {
      for (final c in today)
        if (c.held.startMinute <= minutes) c.group.id,
    };
    final over = {
      for (final c in today)
        if (c.held.endMinute <= minutes) c.group.id,
    };
    final sessionsKnown =
        _groupsLoaded &&
        today.every((c) => _sessionRows.containsKey(c.group.id));
    emit(
      HomeState(
        loaded: true,
        today: _today,
        groupsVisible: _seeGroups,
        classes: today,
        showCollected: _seeMoney,
        showUnpaid: _seeInvoices,
        showConflicts: _seeMoney,
        showRegistrations: _seeStudents,
        showAttendance: _seeAttendance,
        showFollowUps: _seeStudents && _followUp != null,
        followUps: _followUps,
        loadFailed: _failed,
        billing: _summary,
        isOwner: _isOwner,
        onboarding: _isOwner ? _onboarding : null,
        trialDaysLeft: _trialDaysLeft(),
        overdueCount: _seeInvoices ? _overdue : null,
        collectedThisMonth: _seeMoney ? _collected : null,
        month: _seeMoney ? _month : null,
        next: _next(today, minutes),
        unpaidCount: _seeInvoices ? _unpaid : null,
        openConflicts: _seeMoney ? _conflicts : null,
        pendingRegistrations: _seeStudents ? _registrationCount : null,
        missingAttendance: _seeAttendance && sessionsKnown
            ? started.where((id) => _sessionRows[id] == 0).length
            : null,
        unwritten: _logs.isEmpty || !_perms.has(kLogClass)
            ? null
            : over
                  .where((id) => (_sessionRows[id] ?? 0) > 0 && !_logged(id))
                  .length,
      ),
    );
  }

  bool _logged(String groupId) =>
      _logs.any((e) => e.row.groupId == groupId && e.row.date == _today);

  NextSession? _next(List<DayClass> today, int now) {
    // By their hour: the first that is not over is on, or comes next.
    final c = today.where((c) => c.held.endMinute > now).firstOrNull;
    if (c == null) return null;
    final id = c.group.id;
    final rows = _sessionRows[id];
    final last = lastBefore(_logs.where((e) => e.row.groupId == id), _today!);
    return (
      group: c.group,
      time: c.held.time,
      location: c.held.location,
      startsIn: c.held.startMinute - now,
      taken: rows == null ? null : rows > 0,
      change: c.held.change,
      stoppedAt: last.topic?.topic,
      homework: last.homework?.homework,
      logged: _logged(id),
    );
  }

  /// Null while nobody can pay: no trial ends then, so its days are not counted down.
  int? _trialDaysLeft() {
    if (_paymentsOpen != true) return null;
    final s = _summary;
    final end = s?.trialEndsAt;
    if (s == null || s.status != SubStatus.trial || end == null) return null;
    return daysUntil(end, zone: _zone, now: _now());
  }

  @override
  Future<void> close() async {
    _counting?.cancel();
    [..._subs, ..._dayScoped, ..._sessionSubs].forEach(_cancel);
    return super.close();
  }
}
