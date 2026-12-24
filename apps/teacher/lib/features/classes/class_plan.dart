import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/day_label.dart';
import '../../core/pick_sheets.dart';
import '../../core/tenant_clock.dart';
import '../../core/time_label.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../groups/group_labels.dart';
import '../money/receipt_share.dart' show LinkLauncher;
import 'class_log.dart' show saveAndTell;
import 'class_words.dart';

/// Changes one class of [group]: cancels it, moves it, or puts a changed one back. [date] and [time] are its place in the
/// timetable, or those of an extra one; [change] is what was done to it already.
Future<void> changeClass(
  BuildContext context, {
  required ClassesAccess classes,
  required GroupsAccess groups,
  required GroupRow group,
  required String date,
  required String time,
  ClassChange? change,
  LinkLauncher? launch,
}) => _plan(
  context,
  classes,
  groups,
  group,
  launch,
  was: change,
  sheet: (today, changes, busy) => _PlanSheet(
    title: 'حصة ${dayLabelAr(date)}',
    time: time,
    date: date,
    today: today,
    change: change,
    changes: changes,
    busy: busy,
    extra: change?.plan == ClassPlan.extra,
  ),
);

/// Adds one more class to [group], beside its timetable.
Future<void> addClass(
  BuildContext context, {
  required ClassesAccess classes,
  required GroupsAccess groups,
  required GroupRow group,
  LinkLauncher? launch,
}) => _plan(
  context,
  classes,
  groups,
  group,
  launch,
  sheet: (today, changes, busy) => _PlanSheet(
    title: 'حصة زيادة',
    time: null,
    date: null,
    today: today,
    change: null,
    changes: changes,
    busy: busy,
    extra: true,
    usual: group.schedule.firstOrNull,
  ),
);

/// Who else the teacher has at that hour.
typedef _Busy = String? Function(String date, String time, int? minutes);

Future<void> _plan(
  BuildContext context,
  ClassesAccess classes,
  GroupsAccess groups,
  GroupRow group,
  LinkLauncher? launch, {
  ClassChange? was,
  required _PlanSheet Function(
    String today,
    List<ClassChange> changes,
    _Busy busy,
  )
  sheet,
}) async {
  final today = await classes.today();
  final all = await groups.watchAll().first;
  final changed = await classes.watchChanges(today).first;
  if (!context.mounted) return;
  final r = await showBandSheet<_Answer>(
    context,
    (_) => sheet(
      today,
      changesOf(changed.where((e) => e.row.groupId == group.id)),
      (date, time, minutes) => busyWith(
        [for (final e in all) e.group],
        changed,
        group: group,
        date: date,
        time: time,
        minutes: minutes,
      ),
    ),
  );
  if (r == null || !context.mounted) return;
  await saveAndTell(
    context,
    save: () async {
      switch (r) {
        case _Changed(:final change):
          // An extra class is known by its day: on another day it is another one.
          if (was?.plan == ClassPlan.extra && was!.date != change.date) {
            await classes.unplan(group.id, was.date);
          }
          await classes.plan(group.id, change);
        case _Back(:final date):
          await classes.unplan(group.id, date);
      }
    },
    message: switch (r) {
      _Changed(:final change, tell: true) => changeMessage(group, change),
      _ => null,
    },
    launch: launch,
  );
}

sealed class _Answer {
  const _Answer();
}

class _Changed extends _Answer {
  const _Changed(this.change, {required this.tell});
  final ClassChange change;
  final bool tell;
}

class _Back extends _Answer {
  const _Back(this.date);
  final String date;
}

class _PlanSheet extends StatefulWidget {
  const _PlanSheet({
    required this.title,
    required this.time,
    required this.date,
    required this.today,
    required this.change,
    required this.changes,
    required this.busy,
    required this.extra,
    this.usual,
  });

  final String title;

  /// The hour it is held at now; null for one that is still to be added.
  final String? time;

  /// Its own day in the timetable; null for one that is still to be added.
  final String? date;
  final String today;
  final ClassChange? change;

  /// Every change of this group from today on.
  final List<ClassChange> changes;
  final _Busy busy;

  /// One more class, not one of the timetable.
  final bool extra;

  /// What a class of this group is like.
  final ScheduleItem? usual;

  @override
  State<_PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<_PlanSheet> {
  late ClassPlan? _plan = widget.extra ? ClassPlan.extra : widget.change?.plan;
  late String? _day = widget.change?.heldOn;
  late String? _time =
      widget.change?.newTime ?? widget.time ?? widget.usual?.time;
  late int? _minutes = widget.change?.durationMinutes;
  late final _note = TextEditingController(text: widget.change?.note);

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  bool get _isNew => widget.change == null;
  bool get _timed => _plan == ClassPlan.moved || _plan == ClassPlan.extra;
  bool get _ready =>
      _plan != null &&
      (!_timed || (_day != null && _time != null)) &&
      _taken == null;

  /// What was already done to the chosen day of an extra class: a day has one change.
  ClassChange? get _onDay => _plan != ClassPlan.extra
      ? null
      : widget.changes
            .where((c) => c.date == _day && c.date != widget.change?.date)
            .firstOrNull;

  /// Why an extra class cannot be on the chosen day.
  String? get _taken => switch (_onDay?.plan) {
    null || ClassPlan.cancelled => null,
    ClassPlan.extra => 'اليوم ده فيه حصة زيادة أصلًا. اختار يوم تاني.',
    _ => 'حصة اليوم ده اتنقلت ليوم تاني. رجّعها الأول، أو اختار يوم غيره.',
  };

  void _done({required bool tell}) {
    final note = _note.text.trim();
    // A class of the timetable was cancelled that day: held at another hour after all, it is moved.
    final again = _onDay != null;
    Navigator.of(context).pop(
      _Changed(
        ClassChange(
          date: _plan == ClassPlan.extra ? _day! : widget.date!,
          plan: again ? ClassPlan.moved : _plan!,
          newDate: _plan == ClassPlan.moved || again ? _day : null,
          newTime: _timed ? _time : null,
          durationMinutes: _timed ? _minutes : null,
          note: note.isEmpty ? null : note,
        ),
        tell: tell,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    Widget label(String text) => Padding(
      padding: const EdgeInsetsDirectional.only(bottom: 6),
      child: Text(
        text,
        style: MdType.bodyS.copyWith(
          color: c.text,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final asBefore = widget.change;
    final taken = _taken;
    final busy = _timed && taken == null && _day != null && _time != null
        ? widget.busy(_day!, _time!, _minutes)
        : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BandSheetHead(
          title: widget.title,
          section: MdSection.attendance,
          value: _timed && _day != null && _time != null
              ? Builder(
                  builder: (context) => Text(
                    classWhen(_day!, _time!),
                    style: MdType.headline.copyWith(
                      color: MdColors.of(context).text,
                    ),
                  ),
                )
              : widget.time == null
              ? null
              : TimeFigure(widget.time),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.extra) ...[
                Row(
                  spacing: MdSpace.s2,
                  children: [
                    for (final (plan, text) in const [
                      (ClassPlan.cancelled, 'اتلغت'),
                      (ClassPlan.moved, 'اتنقلت لميعاد تاني'),
                    ])
                      Expanded(
                        flex: plan == ClassPlan.moved ? 3 : 2,
                        child: PickCell(
                          key: Key('plan:${plan.wire}'),
                          label: text,
                          selected: _plan == plan,
                          onTap: () => setState(() => _plan = plan),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: MdSpace.s4),
              ],
              if (_timed) ...[
                label('يوم إيه؟'),
                DayCells(
                  value: _day,
                  today: widget.today,
                  last: addDays(widget.today, kMaxPlanDays),
                  onChanged: (d) => setState(() => _day = d),
                ),
                if (taken != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 6),
                    child: Text(
                      taken,
                      key: const Key('dayTaken'),
                      style: MdType.bodyS.copyWith(color: c.warn),
                    ),
                  ),
                const SizedBox(height: MdSpace.s3),
                TimeCells(
                  value: _time,
                  onChanged: (t) => setState(() => _time = t),
                ),
                // A class that moves stays as long as it was.
                if (_plan == ClassPlan.extra) ...[
                  const SizedBox(height: MdSpace.s3),
                  label('الحصة كام ساعة؟'),
                  Row(
                    spacing: MdSpace.s2,
                    children: [
                      for (final m in <int?>{null, 60, 90, 120, ?_minutes})
                        Expanded(
                          child: PickCell(
                            key: Key('planLength:${m ?? 'usual'}'),
                            label: m == null ? 'زي العادة' : hoursFigure(m),
                            semanticLabel: m == null
                                ? null
                                : durationLabelAr(m),
                            selected: m == _minutes,
                            onTap: () => setState(() => _minutes = m),
                          ),
                        ),
                    ],
                  ),
                ],
                if (busy != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 10),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 20,
                          color: c.caution,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'خد بالك، عندك في نفس الوقت: $busy',
                            key: const Key('busyWith'),
                            style: MdType.bodyS.copyWith(color: c.caution),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: MdSpace.s4),
              ],
              if (_plan != null) ...[
                MdTextField(
                  key: const Key('planNote'),
                  label: 'كلمة للأهالي (اختياري)',
                  hint: 'مثلًا: القاعة مش فاضية اليوم ده',
                  controller: _note,
                  maxLength: kMaxPlanNote,
                ),
                const SizedBox(height: 6),
                Text(
                  'اللي معاهم تطبيق العائلة بيوصلهم التغيير لوحده.',
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
                const SizedBox(height: MdSpace.s4),
              ],
              MdButton(
                key: const Key('savePlan'),
                label: 'احفظ',
                expand: true,
                onPressed: _ready ? () => _done(tell: false) : null,
              ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                key: const Key('savePlanAndTell'),
                label: 'احفظ وابعت للجروب',
                icon: Icons.chat_outlined,
                kind: MdButtonKind.ghost,
                expand: true,
                onPressed: _ready ? () => _done(tell: true) : null,
              ),
              if (!_isNew) ...[
                const SizedBox(height: MdSpace.s2),
                MdButton(
                  key: const Key('unplan'),
                  label: widget.extra
                      ? 'الغي الحصة دي'
                      : 'رجّعها لميعادها العادي',
                  kind: widget.extra ? MdButtonKind.danger : MdButtonKind.ghost,
                  expand: true,
                  onPressed: () =>
                      Navigator.of(context).pop(_Back(asBefore!.date)),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A near day in one tap, a farther one from the month's page.
class DayCells extends StatelessWidget {
  const DayCells({
    super.key,
    required this.value,
    required this.today,
    required this.onChanged,
    this.last,
    this.section = MdSection.attendance,
  });

  /// `YYYY-MM-DD`, or null before a day is chosen.
  final String? value;
  final String today;
  final String? last;
  final ValueChanged<String> onChanged;
  final MdSection section;

  @override
  Widget build(BuildContext context) {
    final near = [for (var i = 0; i < 7; i++) addDays(today, i)];
    final far = value != null && !near.contains(value);
    String name(String d) => d == today
        ? 'النهارده'
        : d == near[1]
        ? 'بكرة'
        : '${kDayLabels[weekdayKeyOf(d)]} ${int.parse(d.substring(8))}';
    final cells = [
      for (final d in near)
        PickCell(
          key: Key('near:$d'),
          label: name(d),
          semanticLabel: dayLabelAr(d),
          small: true,
          section: section,
          selected: d == value,
          onTap: () => onChanged(d),
        ),
      PickCell(
        key: const Key('farDay'),
        label: far ? shortDayAr(value!) : 'يوم تاني',
        small: true,
        section: section,
        selected: far,
        onTap: () async {
          final d = await pickDay(
            context,
            title: 'اختار اليوم',
            initial: value ?? today,
            today: today,
            first: today,
            last: last,
            section: section,
          );
          if (d != null) onChanged(d);
        },
      ),
    ];
    return Column(
      children: [
        for (var i = 0; i < cells.length; i += 4) ...[
          if (i > 0) const SizedBox(height: 8),
          Row(
            children: [
              for (final (j, w) in cells.skip(i).take(4).indexed) ...[
                if (j > 0) const SizedBox(width: 8),
                Expanded(child: w),
              ],
            ],
          ),
        ],
      ],
    );
  }
}
