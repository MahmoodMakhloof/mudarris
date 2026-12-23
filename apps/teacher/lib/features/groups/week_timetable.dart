import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/egypt_defaults.dart';
import '../../core/time_label.dart';
import 'group_labels.dart';

/// One class of the week on the timetable.
class _Slot {
  _Slot(this.group, this.item)
    : start = _minutes(item.time),
      day = kDayLabels.keys.toList().indexOf(item.day);

  final GroupRow group;
  final ScheduleItem item;
  final int start;
  final int day;
  int lane = 0;
  int lanes = 1;

  int get end => start + item.durationMinutes;

  static int _minutes(String hhmm) {
    final p = hhmm.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }
}

/// The week at a glance: a column per day, every class a block in its group's
/// colour, as tall as it is long. Days without a class stay as empty columns.
class WeekTimetable extends StatelessWidget {
  const WeekTimetable({super.key, required this.groups, this.onOpen});

  final List<GroupRow> groups;
  final void Function(GroupRow group)? onOpen;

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

  List<_Slot> _slots() {
    final all = [
      for (final g in groups)
        for (final i in g.schedule)
          if (kDayLabels.containsKey(i.day)) _Slot(g, i),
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

  @override
  Widget build(BuildContext context) {
    final slots = _slots();
    if (slots.isEmpty) return const SizedBox.shrink();
    final c = MdColors.of(context);
    final first = slots.first.start ~/ 60;
    final last =
        (slots.map((s) => s.end).reduce((a, b) => a > b ? a : b) + 59) ~/ 60;
    final hours = last - first;
    final perHour = (200 / hours).clamp(26.0, 48.0);
    final height = hours * perHour;
    final small = MdType.label.copyWith(color: c.textMuted, height: 1.2);

    return MdCard(
      raised: true,
      padding: const EdgeInsetsDirectional.fromSTEB(10, 14, 10, 14),
      child: LayoutBuilder(
        builder: (context, box) {
          final col = (box.maxWidth - _axis) / 7;
          return Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: _axis),
                  for (final d in _shortDays)
                    SizedBox(
                      width: col,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(d, maxLines: 1, style: small),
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
                        height: s.item.durationMinutes / 60 * perHour - 2,
                        child: _Block(
                          key: Key('slot:$i'),
                          slot: s,
                          onTap: onOpen == null ? null : () => onOpen!(s.group),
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

class _Block extends StatelessWidget {
  const _Block({super.key, required this.slot, this.onTap});

  final _Slot slot;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hue = groupAccent(slot.group.color, slot.group.id);
    return Semantics(
      button: onTap != null,
      label:
          '${slot.group.name}، ${kDayLabels[slot.item.day]} ${timeLabelAr(slot.item.time)}',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: mdDuration(context, const Duration(milliseconds: 450)),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: hue.color,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  EgyptDefaults.gradeShort(slot.group.gradeYear),
                  textScaler: TextScaler.noScaling,
                  style: MdType.bodyS.copyWith(
                    color: hue.on,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
