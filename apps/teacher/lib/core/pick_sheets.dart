import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart' show ymd;
import 'package:mudarris_design/mudarris_design.dart';

import 'day_label.dart';
import 'tenant_clock.dart';
import 'time_label.dart';

/// Opens [builder] as a sheet with a coloured head, over the root navigator and above the keyboard.
Future<T?> showBandSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      clipBehavior: Clip.antiAlias,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: SingleChildScrollView(child: builder(sheetContext)),
      ),
    );

/// The head of a sheet: what is being chosen, the choice so far in figures, and a way out.
class BandSheetHead extends StatelessWidget {
  const BandSheetHead({
    super.key,
    required this.title,
    required this.section,
    this.value,
  });

  final String title;
  final MdSection section;
  final Widget? value;

  @override
  Widget build(BuildContext context) => MdBand(
    section: section,
    padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 14),
    child: Builder(
      builder: (context) {
        final on = MdColors.of(context).text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MdType.titleL.copyWith(color: on),
                  ),
                ),
                MdHeaderButton(
                  key: const Key('closeSheet'),
                  tooltip: 'إلغاء',
                  icon: Icons.close_rounded,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            ?value,
          ],
        );
      },
    ),
  );
}

/// One square of a picker: an hour, a minute, a day.
class PickCell extends StatelessWidget {
  const PickCell({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.section = MdSection.attendance,
    this.marked = false,
    this.height = 48,
    this.small = false,
    this.semanticLabel,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final MdSection section;

  /// Outlined in the colour: today.
  final bool marked;
  final double height;

  /// Seven in a line: a day's name.
  final bool small;

  /// What is read aloud when [label] is short for something.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final (fill, on) = c.solid(section);
    final radius = BorderRadius.circular(MdRadius.md);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: mdDuration(context, MdMotion.fast),
          height: height,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: small ? 1 : 6),
          decoration: BoxDecoration(
            color: selected ? fill : c.surfaceSunken,
            borderRadius: radius,
            border: marked && !selected
                ? Border.all(color: fill, width: 2)
                : null,
          ),
          child: MediaQuery.withClampedTextScaling(
            // One size for the whole row: a word that shrinks by itself looks like a different kind of choice.
            maxScaleFactor: small ? 1 : 1.12,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                semanticsLabel: semanticLabel,
                style:
                    (small
                            ? MdType.bodyStrong.copyWith(fontSize: 14)
                            : MdType.titleM)
                        .copyWith(
                          color: selected
                              ? on
                              : onTap == null
                              ? c.idle
                              : c.text,
                        ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The hour of a class by squares: the hour, the minutes, and morning or evening. No typing and no dial. Classes are in
/// the afternoon unless the teacher says so.
class TimeCells extends StatelessWidget {
  const TimeCells({
    super.key,
    required this.value,
    required this.onChanged,
    this.section = MdSection.attendance,
    this.withMinutes = true,
  });

  /// `HH:MM`, or null before an hour is chosen.
  final String? value;
  final ValueChanged<String> onChanged;
  final MdSection section;

  /// False asks for a whole hour.
  final bool withMinutes;

  @override
  Widget build(BuildContext context) {
    final p = (value ?? '').split(':');
    final h24 = int.tryParse(p.first);
    final minute = p.length > 1 ? p[1] : '00';
    final morning = h24 != null && h24 < 12;
    final h12 = h24 == null ? null : (h24 % 12 == 0 ? 12 : h24 % 12);
    String at(int hour, String min, {required bool am}) {
      final h = hour % 12 + (am ? 0 : 12);
      return '${'$h'.padLeft(2, '0')}:$min';
    }

    Widget grid(List<Widget> cells, {int by = 6}) => Column(
      children: [
        for (var i = 0; i < cells.length; i += by) ...[
          if (i > 0) const SizedBox(height: 8),
          Row(
            children: [
              for (final (j, w) in cells.skip(i).take(by).indexed) ...[
                if (j > 0) const SizedBox(width: 8),
                Expanded(child: w),
              ],
            ],
          ),
        ],
      ],
    );
    // Classes start on the quarter; any other minute, set elsewhere, keeps its own square.
    final minutes = {'00', '15', '30', '45', minute}.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PickLabel('الساعة'),
        grid([
          for (var h = 1; h <= 12; h++)
            PickCell(
              key: Key('hour:$h'),
              label: '$h',
              section: section,
              selected: h == h12,
              onTap: () => onChanged(at(h, minute, am: morning)),
            ),
        ]),
        if (withMinutes) ...[
          const SizedBox(height: MdSpace.s3),
          const _PickLabel('الدقايق'),
          grid([
            for (final m in minutes)
              PickCell(
                key: Key('minute:$m'),
                label: m,
                section: section,
                selected: h12 != null && m == minute,
                onTap: h12 == null
                    ? null
                    : () => onChanged(at(h12, m, am: morning)),
              ),
          ], by: minutes.length),
        ],
        const SizedBox(height: MdSpace.s3),
        Row(
          children: [
            for (final (am, label) in const [
              (true, 'صباحًا'),
              (false, 'مساءً'),
            ]) ...[
              if (!am) const SizedBox(width: 8),
              Expanded(
                child: PickCell(
                  key: Key(am ? 'am' : 'pm'),
                  label: label,
                  section: section,
                  selected: h12 != null && am == morning,
                  onTap: h12 == null
                      ? null
                      : () => onChanged(at(h12, minute, am: am)),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _PickLabel extends StatelessWidget {
  const _PickLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: 6),
    child: Text(
      text,
      style: MdType.bodyS.copyWith(
        color: MdColors.of(context).text,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// `5:30 العصر` in figures for a sheet's head, or a question before an hour is chosen.
class TimeFigure extends StatelessWidget {
  const TimeFigure(this.value, {super.key});

  final String? value;

  @override
  Widget build(BuildContext context) => value == null
      ? Text(
          'اختار الساعة',
          style: MdType.headline.copyWith(color: MdColors.of(context).text),
        )
      : MdClock(clockOf(value!), part: dayPartAr(value!), size: 56);
}

/// Asks for a whole hour of the day (0 to 23); null when closed.
Future<int?> pickHour(
  BuildContext context, {
  required String title,
  required int initial,
  MdSection section = MdSection.info,
}) => showBandSheet<int>(
  context,
  (_) => _HourSheet(title: title, initial: initial, section: section),
);

class _HourSheet extends StatefulWidget {
  const _HourSheet({
    required this.title,
    required this.initial,
    required this.section,
  });

  final String title;
  final int initial;
  final MdSection section;

  @override
  State<_HourSheet> createState() => _HourSheetState();
}

class _HourSheetState extends State<_HourSheet> {
  late String _at = '${'${widget.initial}'.padLeft(2, '0')}:00';

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BandSheetHead(
        title: widget.title,
        section: widget.section,
        value: TimeFigure(_at),
      ),
      Padding(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TimeCells(
              value: _at,
              section: widget.section,
              withMinutes: false,
              onChanged: (v) => setState(() => _at = v),
            ),
            const SizedBox(height: MdSpace.s4),
            MdButton(
              key: const Key('saveHour'),
              label: 'تمام',
              expand: true,
              onPressed: () =>
                  Navigator.of(context).pop(int.parse(_at.substring(0, 2))),
            ),
          ],
        ),
      ),
    ],
  );
}

const _weekHeads = ['س', 'ح', 'ن', 'ث', 'ر', 'خ', 'ج'];

/// Asks for a day on a month's page; null when closed. [initial], [today], [first] and [last] are `YYYY-MM-DD`.
Future<String?> pickDay(
  BuildContext context, {
  required String title,
  required String initial,
  String? today,
  String? first,
  String? last,
  MdSection section = MdSection.attendance,
}) => showBandSheet<String>(
  context,
  (_) => _DaySheet(
    title: title,
    initial: initial,
    today: today,
    first: first,
    last: last,
    section: section,
  ),
);

class _DaySheet extends StatefulWidget {
  const _DaySheet({
    required this.title,
    required this.initial,
    required this.today,
    required this.first,
    required this.last,
    required this.section,
  });

  final String title;
  final String initial;
  final String? today;
  final String? first;
  final String? last;
  final MdSection section;

  @override
  State<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends State<_DaySheet> {
  late DateTime _month = () {
    final d = DateTime.tryParse('${widget.initial}T00:00:00Z');
    final t = d ?? DateTime.now();
    return DateTime.utc(t.year, t.month);
  }();

  void _step(int by) =>
      setState(() => _month = DateTime.utc(_month.year, _month.month + by));

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final days = DateTime.utc(_month.year, _month.month + 1, 0).day;
    // The week starts on Saturday.
    final lead = (_month.weekday + 1) % 7;
    final cells = <Widget>[
      for (var i = 0; i < lead; i++) const SizedBox(),
      for (var d = 1; d <= days; d++) _day(d),
    ];
    while (cells.length % 7 != 0) {
      cells.add(const SizedBox());
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BandSheetHead(
          title: widget.title,
          section: widget.section,
          value: Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
            child: Row(
              children: [
                MdHeaderButton(
                  key: const Key('prevMonthPage'),
                  tooltip: 'الشهر اللي قبله',
                  icon: Icons.chevron_left_rounded,
                  onTap: () => _step(-1),
                ),
                Expanded(
                  child: Text(
                    '${kMonthsAr[_month.month - 1]} ${_month.year}',
                    textAlign: TextAlign.center,
                    style: MdType.titleL.copyWith(
                      color: c.solid(widget.section).$2,
                    ),
                  ),
                ),
                MdHeaderButton(
                  key: const Key('nextMonthPage'),
                  tooltip: 'الشهر اللي بعده',
                  icon: Icons.chevron_right_rounded,
                  onTap: () => _step(1),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 20),
          child: Column(
            children: [
              Row(
                children: [
                  for (final h in _weekHeads)
                    Expanded(
                      child: Text(
                        h,
                        textAlign: TextAlign.center,
                        style: MdType.bodyS.copyWith(color: c.textMuted),
                      ),
                    ),
                ],
              ),
              for (var i = 0; i < cells.length; i += 7)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 6),
                  child: Row(
                    children: [
                      for (final (j, w) in cells.skip(i).take(7).indexed) ...[
                        if (j > 0) const SizedBox(width: 6),
                        Expanded(child: w),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _day(int d) {
    final date = ymd(DateTime(_month.year, _month.month, d));
    final out =
        (widget.first != null && date.compareTo(widget.first!) < 0) ||
        (widget.last != null && date.compareTo(widget.last!) > 0);
    return PickCell(
      key: Key('day:$date'),
      label: '$d',
      height: 44,
      section: widget.section,
      selected: date == widget.initial,
      marked: date == widget.today,
      onTap: out ? null : () => Navigator.of(context).pop(date),
    );
  }
}

/// `بكرة`, `النهارده`, or the day and month.
String nearDayLabelAr(String date, String? today) {
  if (today != null) {
    if (date == today) return 'النهارده، ${dayLabelAr(date)}';
    if (date == addDays(today, 1)) return 'بكرة، ${dayLabelAr(date)}';
    if (date == addDays(today, -1)) return 'امبارح، ${dayLabelAr(date)}';
  }
  return dayLabelAr(date);
}
