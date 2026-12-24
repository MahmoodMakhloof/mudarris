import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/day_label.dart';
import '../../core/pick_sheets.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/session_support.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_log.dart';
import '../classes/class_words.dart';
import '../money/receipt_share.dart' show LinkLauncher;

/// How tall the bar of buttons under a marking board is.
const kBoardActionsHeight = 74.0;

/// The state both marking boards share (attendance roll call, homework): the
/// active groups, the selected group and day, the active roster and the marks of
/// that group and day. Switching groups resets roster and marks at once, "today"
/// is re-read before each action and on app resume, and only active students are
/// listed.
abstract class SessionBoardState<W extends StatefulWidget, E> extends State<W>
    with WidgetsBindingObserver {
  GroupsAccess get groupsAccess;
  StudentsAccess get studentsAccess;

  /// `YYYY-MM-DD`; the tenant's today when null.
  String? get initialDate;

  /// The group to open on; the first one when null or gone.
  String? get initialGroupId => null;

  /// What classes were about, and the ones not as the timetable says; null leaves all of it out.
  ClassesAccess? get classesAccess => null;

  /// The lessons to pick from while writing what was taught.
  QuestionBankAccess? get bankAccess => null;
  LinkLauncher? get launcher => null;

  Future<String> readToday();
  Stream<List<E>> watchMarks(String groupId, String date);
  String studentIdOf(E entry);

  List<GroupRow> groups = const [];

  /// All of them by id, the archived too: whose student somebody is.
  Map<String, GroupRow> everyGroup = const {};
  String? groupId;
  String? today;
  String? date;
  List<StudentRow> roster = const [];

  /// False until the group's students are read, when an empty [roster] says nothing.
  bool rosterKnown = false;
  Map<String, E> marks = const {};

  /// The days of the group with something written or changed, newest first.
  List<ClassDayEntry> classDays = const [];
  String? dateError;

  /// The shown day is the tenant's today until the teacher steps to another.
  bool followToday = true;
  bool busy = false;

  StreamSubscription<List<GroupEntry>>? _groupsSub;
  StreamSubscription<List<StudentEntry>>? _rosterSub;
  StreamSubscription<List<E>>? _marksSub;
  StreamSubscription<List<ClassDayEntry>>? _daysSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    followToday = initialDate == null;
    date = initialDate;
    _groupsSub = groupsAccess.watchAll().listen((list) {
      final active = [
        for (final e in list)
          if (e.group.status == GroupStatus.active) e.group,
      ];
      if (!mounted) return;
      setState(() {
        groups = active;
        everyGroup = {for (final e in list) e.group.id: e.group};
      });
      if (groupId == null || !active.any((g) => g.id == groupId)) {
        if (active.isEmpty) return;
        final wanted = groupId == null ? initialGroupId : null;
        selectGroup(
          active.any((g) => g.id == wanted) ? wanted! : active.first.id,
        );
      }
    });
    readToday().then((t) {
      if (!mounted) return;
      setState(() => today = t);
      if (date == null) {
        date = t;
        _watchMarks();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _groupsSub?.cancel();
    _rosterSub?.cancel();
    _marksSub?.cancel();
    _daysSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshToday();
  }

  /// Re-reads the tenant's today (midnight can pass while the page is open); a
  /// page showing "today" moves to the new day.
  Future<void> refreshToday() async {
    final String t;
    try {
      t = await readToday();
    } on Object {
      return;
    }
    if (!mounted || t == today) return;
    setState(() {
      today = t;
      if (followToday) {
        date = t;
        marks = const {};
        dateError = null;
      }
    });
    if (followToday) _watchMarks();
  }

  void selectGroup(String id) {
    setState(() {
      groupId = id;
      roster = const [];
      rosterKnown = false;
      marks = const {};
      classDays = const [];
    });
    _daysSub?.cancel();
    _daysSub = classesAccess?.watchGroup(id).listen((list) {
      if (mounted) setState(() => classDays = list);
    });
    _rosterSub?.cancel();
    _rosterSub = studentsAccess
        .watch(groupId: id, status: StudentStatus.active)
        .listen((list) {
          if (!mounted) return;
          setState(() {
            roster = [for (final e in list) e.student];
            rosterKnown = true;
          });
          boardChanged();
        });
    _watchMarks();
  }

  void _watchMarks() {
    _marksSub?.cancel();
    final g = groupId;
    final d = date;
    if (g == null || d == null) return;
    boardOpened(g, d);
    _marksSub = watchMarks(g, d).listen((list) {
      if (!mounted) return;
      setState(() => marks = {for (final e in list) studentIdOf(e): e});
      boardChanged();
    });
  }

  /// Another group or day is on the page: a page with more to watch starts here.
  void boardOpened(String groupId, String date) {}

  /// Whoever is on the page without being one of the group, once read.
  final _people = <String, StudentRow>{};
  bool _finding = false;

  /// Ids of everybody who belongs on the page for the day: the marked ones, and more on a page that knows more.
  Set<String> get here => {...marks.keys};

  /// Of [here], the ones who are not the group's own.
  List<StudentRow> get outside {
    if (!rosterKnown) return const [];
    final own = {for (final s in roster) s.id};
    return [
      for (final id in here)
        if (!own.contains(id)) ?_people[id],
    ]..sort((a, b) => a.name.compareTo(b.name));
  }

  /// [s] is on the page from now on.
  void know(StudentRow s) => _people[s.id] = s;

  /// Where one of [outside] is from.
  String fromAr(StudentRow s) => s.groupId == null
      ? 'من غير مجموعة'
      : s.groupId == groupId
      ? 'متوقف دلوقتي'
      : 'من ${everyGroup[s.groupId]?.name ?? 'مجموعة تانية'}';

  /// The students or the marks changed: reads who the ones from outside are.
  Future<void> boardChanged() async {
    if (_finding || !rosterKnown) return;
    final own = {for (final s in roster) s.id};
    if (here.every((id) => own.contains(id) || _people.containsKey(id))) return;
    _finding = true;
    try {
      final all = await studentsAccess.watch().first;
      if (mounted) setState(() => all.map((e) => e.student).forEach(know));
    } on Object {
      // The next change asks again.
    } finally {
      _finding = false;
    }
  }

  bool get beyondTomorrow {
    final t = today;
    final d = date;
    return t != null && d != null && d.compareTo(addDays(t, 1)) > 0;
  }

  void step(int days) {
    final d = date;
    final t = today;
    if (d == null || t == null) return;
    final next = addDays(d, days);
    if (next.compareTo(addDays(t, 1)) > 0) {
      setState(() => dateError = kDateTooFarMessage);
      return;
    }
    setState(() {
      date = next;
      followToday = false;
      dateError = null;
      marks = const {};
    });
    _watchMarks();
  }

  /// Jumps to any day up to tomorrow, chosen on a month's page.
  Future<void> chooseDay() async {
    final t = today, d = date;
    if (t == null || d == null) return;
    final picked = await pickDay(
      context,
      title: 'اختار اليوم',
      initial: d,
      today: t,
      last: addDays(t, 1),
      section: daySection,
    );
    if (picked == null || picked == date || !mounted) return;
    setState(() {
      date = picked;
      followToday = picked == today;
      dateError = null;
      marks = const {};
    });
    _watchMarks();
  }

  /// The colour of the month's page.
  MdSection get daySection => MdSection.attendance;

  /// False (with the message shown) when the date is refused; nothing is
  /// enqueued then.
  bool dateOk() {
    if (beyondTomorrow) {
      setState(() => dateError = kDateTooFarMessage);
      return false;
    }
    return true;
  }

  /// Runs one action with today re-read first and the date rule applied.
  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await refreshToday();
      if (!dateOk()) return;
      await action();
    } on SessionDateTooFar catch (e) {
      if (mounted) setState(() => dateError = e.message);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('متحفظش. جرّب تاني.')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  GroupRow? get group {
    for (final g in groups) {
      if (g.id == groupId) return g;
    }
    return null;
  }

  /// What is written about the class on the shown day, or changed in it.
  ClassDayEntry? get classDay {
    for (final e in classDays) {
      if (e.row.date == date) return e;
    }
    return null;
  }

  /// Nothing is written about the shown class yet.
  bool get logEmpty =>
      classDay?.row.topic == null && classDay?.row.homework == null;

  /// Opens the sheet for what was taught and the homework.
  Future<void> writeLog() async {
    final g = group, d = date;
    if (g == null || d == null || !dateOk()) return;
    await writeClassLog(
      context,
      classes: classesAccess!,
      group: g,
      date: d,
      bank: bankAccess,
      launch: launcher,
    );
  }

  /// The class of the shown day was cancelled or moved away: said by [buildClassNotice].
  bool get classGone {
    final change = classDay?.row.change;
    return change != null && change.heldOn != date;
  }

  Widget buildClassNotice(BuildContext context) {
    final c = MdColors.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
      child: MdCard(
        key: const Key('classNotice'),
        child: Row(
          children: [
            Icon(Icons.event_busy_outlined, color: c.caution),
            const SizedBox(width: MdSpace.s3),
            Expanded(
              child: Text(
                'حصة اليوم ده ${changeLineAr(classDay!.row.change!)}.',
                style: MdType.body.copyWith(color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget buildGroupChips() => MdChipBar(
    children: [
      for (final g in groups)
        MdChip(
          key: Key('group:${g.id}'),
          label: g.name,
          selected: g.id == groupId,
          color: groupAccent(g.color, g.id).color,
          onTap: () => selectGroup(g.id),
        ),
    ],
  );

  Widget buildDayStepper(BuildContext context) {
    final c = MdColors.of(context);
    final d = date;
    return Row(
      children: [
        MdHeaderButton(
          key: const Key('prevDay'),
          tooltip: 'اليوم اللي قبله',
          icon: Icons.chevron_left_rounded,
          onTap: () => step(-1),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
            child: InkWell(
              key: const Key('chooseDay'),
              borderRadius: BorderRadius.circular(MdRadius.md),
              onTap: chooseDay,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      d == null
                          ? ''
                          : d == today
                          ? 'النهارده، ${dayLabelAr(d)}'
                          : dayLabelAr(d),
                      key: Key('date:$d'),
                      maxLines: 1,
                      style: MdType.titleM.copyWith(color: c.text),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        MdHeaderButton(
          key: const Key('nextDay'),
          tooltip: 'اليوم اللي بعده',
          icon: Icons.chevron_right_rounded,
          onTap: () => step(1),
        ),
      ],
    );
  }

  Widget buildDateError(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
    child: Text(
      dateError!,
      key: const Key('dateError'),
      textAlign: TextAlign.center,
      style: MdType.caption.copyWith(color: MdColors.of(context).warn),
    ),
  );
}
