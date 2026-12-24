import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/day_label.dart';
import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../../core/time_label.dart';
import '../../data/repos/classes_repository.dart';
import '../classes/class_words.dart';
import 'group_labels.dart';

/// One class on the timetable.
class _Slot {
  _Slot(this.group, this.day, this.time, this.minutes, {this.gone = false})
    : start = HeldClass.minutesOf(time);

  final GroupRow group;

  /// 0 is Saturday.
  final int day;
  final String time;
  final int minutes;
  final int start;

  /// Cancelled or moved away: its place is only outlined.
  final bool gone;
  int lane = 0;
  int lanes = 1;

  int get end => start + minutes;
}

/// The week at a glance: a column per day, every class a block in its group's colour, as tall as it is long. Days without a
/// class stay as empty columns.
///
/// With [today] it is a real week, this one first: its dates, today marked, and the classes that were cancelled, moved or
/// added in it. Without it, it is the timetable itself.
class WeekTimetable extends StatefulWidget {
  const WeekTimetable({
    super.key,
    required this.groups,
    this.changes = const [],
    this.today,
    this.onOpen,
  });

  final List<GroupRow> groups;
  final List<ClassDayEntry> changes;

  /// `YYYY-MM-DD`.
  final String? today;
  final void Function(GroupRow group)? onOpen;

  @override
  State<WeekTimetable> createState() => _WeekTimetableState();
}

class _WeekTimetableState extends State<WeekTimetable> {
  static const _shortDays = [
    'سبت',
    'حد',
    'اتنين',
    'تلات',
    'أربع',
    'خميس',
    'جمعة',
  ];
  static const _axis = 24.0;

  /// Weeks from this one.
  int _week = 0;

  static final _dayKeys = kDayLabels.keys.toList();

  /// The Saturday the shown week starts with.
  String? get _start {
    final today = widget.today;
    if (today == null) return null;
    return addDays(today, _week * 7 - _dayKeys.indexOf(weekdayKeyOf(today)));
  }

  List<_Slot> _slots(String? start) {
    final all = <_Slot>[
      if (start == null)
        for (final g in widget.groups)
          for (final i in g.schedule)
            if (_dayKeys.contains(i.day))
              _Slot(g, _dayKeys.indexOf(i.day), i.time, i.durationMinutes),
      if (start != null)
        for (final g in widget.groups) ..._real(g, start),
    ]..sort((a, b) => a.start.compareTo(b.start));
    // Classes that overlap on one day share its width.
    for (var d = 0; d < 7; d++) {
      final day = [
        for (final s in all)
          if (s.day == d) s,
      ];
      for (final s in day) {
        final before = day
            .takeWhile((o) => o != s)
            .where((o) => o.end > s.start)
            .toList();
        while (before.any((o) => o.lane == s.lane)) {
          s.lane++;
        }
        for (final o in [...before, s]) {
          final n = before.fold(s.lane, (m, x) => x.lane > m ? x.lane : m) + 1;
          if (n > o.lanes) o.lanes = n;
        }
      }
    }
    return all;
  }

  /// The classes of [g] in the week from [start], and the places of the ones that are not held.
  List<_Slot> _real(GroupRow g, String start) {
    final week = weekOf(g);
    final changes = changesOf(
      widget.changes.where((e) => e.row.groupId == g.id),
    );
    final out = <_Slot>[];
    for (var d = 0; d < 7; d++) {
      final date = addDays(start, d);
      for (final h in classesOn(date, week, changes)) {
        out.add(_Slot(g, d, h.time, h.durationMinutes));
      }
      final away = changes.any(
        (c) =>
            c.date == date &&
            (c.plan == ClassPlan.cancelled || c.plan == ClassPlan.moved),
      );
      if (!away) continue;
      for (final s in week) {
        if (s.day != _dayKeys[d]) continue;
        out.add(_Slot(g, d, s.time, s.durationMinutes, gone: true));
      }
    }
    return out;
  }

  String _weekLabel(String start) => switch (_week) {
    0 => 'الأسبوع ده',
    1 => 'الأسبوع الجاي',
    -1 => 'الأسبوع اللي فات',
    _ => '${shortDayAr(start)} لـ ${shortDayAr(addDays(start, 6))}',
  };

  @override
  Widget build(BuildContext context) {
    final start = _start;
    final slots = _slots(start);
    // The hours of the timetable itself hold the height still while the weeks are turned.
    final usual = start == null ? slots : [..._slots(null), ...slots];
    if (usual.isEmpty) return const SizedBox.shrink();
    final c = MdColors.of(context);
    final first =
        usual.map((s) => s.start).reduce((a, b) => a < b ? a : b) ~/ 60;
    final last =
        (usual.map((s) => s.end).reduce((a, b) => a > b ? a : b) + 59) ~/ 60;
    final hours = last - first;
    final perHour = (200 / hours).clamp(26.0, 48.0);
    final height = hours * perHour;
    final small = MdType.label.copyWith(color: c.textMuted, height: 1.2);
    final todayAt = start == null || _week != 0
        ? null
        : _dayKeys.indexOf(weekdayKeyOf(widget.today!));

    return MdCard(
      raised: true,
      padding: EdgeInsetsDirectional.fromSTEB(
        10,
        start == null ? 14 : 6,
        10,
        14,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final col = (box.maxWidth - _axis) / 7;
          return Column(
            children: [
              if (start != null)
                Row(
                  children: [
                    IconButton(
                      key: const Key('prevWeek'),
                      tooltip: 'الأسبوع اللي قبله',
                      onPressed: () => setState(() => _week--),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: InkWell(
                        onTap: _week == 0
                            ? null
                            : () => setState(() => _week = 0),
                        child: Text(
                          _weekLabel(start),
                          key: const Key('weekLabel'),
                          textAlign: TextAlign.center,
                          style: MdType.titleM.copyWith(color: c.text),
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('nextWeek'),
                      tooltip: 'الأسبوع اللي بعده',
                      onPressed: () => setState(() => _week++),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              Row(
                children: [
                  const SizedBox(width: _axis),
                  for (final (i, d) in _shortDays.indexed)
                    SizedBox(
                      width: col,
                      child: _DayHead(
                        d,
                        date: start == null ? null : addDays(start, i),
                        isToday: i == todayAt,
                        style: small,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var h = 0; h <= hours; h++) ...[
                      PositionedDirectional(
                        top: h * perHour,
                        start: _axis,
                        end: 0,
                        child: Container(height: 1, color: c.surfaceSunken),
                      ),
                      if (h < hours && (perHour >= 34 || h.isEven))
                        PositionedDirectional(
                          top: h * perHour - 7,
                          start: 0,
                          width: _axis - 4,
                          child: Text(
                            '${(first + h) % 12 == 0 ? 12 : (first + h) % 12}',
                            textAlign: TextAlign.center,
                            textScaler: TextScaler.noScaling,
                            style: small,
                          ),
                        ),
                    ],
                    for (final (i, s) in slots.indexed)
                      PositionedDirectional(
                        top: (s.start - first * 60) / 60 * perHour + 1,
                        start:
                            _axis + col * s.day + col * s.lane / s.lanes + 1.5,
                        width: col / s.lanes - 3,
                        height: s.minutes / 60 * perHour - 2,
                        child: _Block(
                          key: Key('slot:$i'),
                          slot: s,
                          onTap: widget.onOpen == null
                              ? null
                              : () => widget.onOpen!(s.group),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A day over its column: its name, and in a real week its date.
class _DayHead extends StatelessWidget {
  const _DayHead(
    this.name, {
    required this.date,
    required this.isToday,
    required this.style,
  });

  final String name;
  final String? date;
  final bool isToday;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (fill, on) = c.solid(MdSection.attendance);
    final d = date;
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(name, maxLines: 1, style: style),
        ),
        if (d != null)
          Container(
            constraints: const BoxConstraints(minWidth: 26),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: isToday
                ? BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(8),
                  )
                : null,
            child: Text(
              '${int.parse(d.substring(8))}',
              textAlign: TextAlign.center,
              textScaler: TextScaler.noScaling,
              semanticsLabel: dayLabelAr(d),
              style: MdType.bodyStrong.copyWith(
                color: isToday ? on : c.text,
                height: 1.3,
              ),
            ),
          ),
      ],
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({super.key, required this.slot, this.onTap});

  final _Slot slot;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final hue = groupAccent(slot.group.color, slot.group.id);
    final gone = slot.gone;
    final ink = gone ? c.textMuted : hue.on;
    return Semantics(
      button: onTap != null,
      label: [
        slot.group.name,
        '${kDayLabels.values.elementAt(slot.day)} ${timeLabelAr(slot.time)}',
        if (gone) 'مفيش حصة',
      ].join('، '),
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: mdDuration(context, const Duration(milliseconds: 450)),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: gone ? c.surface : hue.color,
          border: gone ? Border.all(color: c.outline, width: 1.5) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  children: [
                    Text(
                      EgyptDefaults.gradeShort(slot.group.gradeYear),
                      textScaler: TextScaler.noScaling,
                      style: MdType.bodyS.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                        decoration: gone ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    // Two groups of one grade have the same word: the hour tells them apart.
                    if (!gone)
                      Text(
                        clockOf(slot.time),
                        textScaler: TextScaler.noScaling,
                        style: MdType.label.copyWith(color: ink, height: 1.2),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
