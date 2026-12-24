import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/teacher_theme.dart';
import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../core/months.dart';
import 'month_data.dart';

Color toneColor(MdColors c, DayTone t) => switch (t) {
  DayTone.good => c.ok,
  DayTone.bad => c.warn,
  DayTone.mid => c.caution,
  DayTone.neutral => c.textMuted,
};

/// The same state as a dot or a day's circle, with the ink that reads on it.
(Color, Color) toneFill(MdColors c, DayTone t) => switch (t) {
  DayTone.good => (c.ok, c.surface),
  DayTone.bad => (c.warnFill, c.onWarnFill),
  DayTone.mid => (c.cautionFill, c.onCautionFill),
  DayTone.neutral => (c.idle, c.text),
};

/// The month on the teacher's band with its counts on a card over the edge, the
/// calendar with a square per recorded day, and the day list. Teacher notes show only when [showNotes] (parent mode) and the day has one.
class MonthView extends StatelessWidget {
  const MonthView({
    super.key,
    required this.data,
    required this.showNotes,
    required this.canPrev,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
    this.banner,
    this.legend = const [],
  });

  final MonthData data;
  final bool showNotes;
  final bool canPrev;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final Widget? banner;

  /// Status labels with their tones, shown under the calendar.
  final List<(String, DayTone)> legend;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final byDate = {for (final d in data.days) d.date: d};
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        TeacherBand(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 12),
          overlap: MdCard(
            raised: true,
            padding: const EdgeInsetsDirectional.fromSTEB(8, 12, 8, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final k in data.counts)
                  Expanded(
                    child: Column(
                      key: Key('count-${k.key}'),
                      children: [
                        MdRollingText(
                          '${k.value}',
                          style: MdType.displayL.copyWith(
                            color: k.value == 0
                                ? c.textMuted
                                : toneColor(c, k.tone),
                            height: 1.2,
                          ),
                        ),
                        // One word: in large text it gets smaller, and never breaks in its middle.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            k.label,
                            style: MdType.caption.copyWith(color: c.text),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          child: MonthHeader(
            month: data.month,
            canPrev: canPrev,
            canNext: canNext,
            onPrev: onPrev,
            onNext: onNext,
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            MdSpace.s4,
            MdSpace.s3,
            MdSpace.s4,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (banner != null) ...[
                banner!,
                const SizedBox(height: MdSpace.s3),
              ],
              if (data.ask case (final from, final words)) ...[
                _Ask(from, words),
                const SizedBox(height: MdSpace.s3),
              ],
              MdCard(
                child: _Grid(data: data, byDate: byDate, colors: c),
              ),
              if (legend.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s2),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: MdSpace.s3,
                  runSpacing: MdSpace.s1,
                  children: [
                    for (final (label, tone) in legend)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Dot(color: toneFill(c, tone).$1, size: 9),
                          const SizedBox(width: MdSpace.s1),
                          Text(
                            label,
                            style: MdType.caption.copyWith(color: c.textMuted),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
              const SizedBox(height: MdSpace.s4),
              if (data.days.isEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.all(MdSpace.s4),
                  child: Text(
                    monthEmpty,
                    textAlign: TextAlign.center,
                    style: MdType.body.copyWith(color: c.textMuted),
                  ),
                )
              else
                for (final d in data.days) ...[
                  _DayRow(mark: d, showNote: showNotes, colors: c),
                  const SizedBox(height: MdSpace.s2),
                ],
            ],
          ),
        ),
      ],
    );
  }
}

/// What is asked for the next class.
class _Ask extends StatelessWidget {
  const _Ask(this.from, this.words);

  final String from;
  final String words;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MdCard(
      key: const Key('month-ask'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MdIconTile(
            Icons.menu_book_outlined,
            section: MdSection.homework,
            size: 42,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  homeworkAsked,
                  style: MdType.titleM.copyWith(color: c.text),
                ),
                Text(from, style: MdType.bodyS.copyWith(color: c.textMuted)),
                const SizedBox(height: MdSpace.s1),
                MdReadText(words, style: MdType.bodyL.copyWith(color: c.text)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class MonthHeader extends StatelessWidget {
  const MonthHeader({
    super.key,
    required this.month,
    required this.canPrev,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
  });
  final String month;
  final bool canPrev;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      // RTL: the start side is the right, "previous" points right.
      IconButton(
        key: const Key('month-prev'),
        tooltip: monthPrev,
        onPressed: canPrev ? onPrev : null,
        icon: const Icon(Icons.chevron_left_rounded, size: 30),
      ),
      Expanded(
        child: Text(
          monthYear(month),
          key: const Key('month-title'),
          textAlign: TextAlign.center,
          style: MdType.headline.copyWith(color: MdColors.of(context).text),
        ),
      ),
      IconButton(
        key: const Key('month-next'),
        tooltip: monthNext,
        onPressed: canNext ? onNext : null,
        icon: const Icon(Icons.chevron_right_rounded, size: 30),
      ),
    ],
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.size});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _Grid extends StatelessWidget {
  const _Grid({required this.data, required this.byDate, required this.colors});
  final MonthData data;
  final Map<String, DayMark> byDate;
  final MdColors colors;

  @override
  Widget build(BuildContext context) {
    final lead = leadingBlanks(data.month);
    final n = daysInMonth(data.month);
    final cells = lead + n;
    final rows = (cells / 7).ceil();
    return Column(
      children: [
        Row(
          children: [
            for (final w in monthWeekdayInitials)
              Expanded(
                child: Text(
                  w,
                  textAlign: TextAlign.center,
                  style: MdType.caption.copyWith(color: colors.textMuted),
                ),
              ),
          ],
        ),
        const SizedBox(height: MdSpace.s1),
        for (var r = 0; r < rows; r++)
          Row(
            children: [
              for (var i = r * 7; i < r * 7 + 7; i++)
                Expanded(child: _cell(i - lead + 1, n)),
            ],
          ),
      ],
    );
  }

  Widget _cell(int day, int n) {
    if (day < 1 || day > n) return const SizedBox(height: 36);
    final date = '${data.month}-${day.toString().padLeft(2, '0')}';
    final mark = byDate[date];
    final isToday = date == data.today;
    final fill = mark == null ? null : toneFill(colors, mark.tone);
    return Semantics(
      label: mark == null ? '$day' : '$day ${mark.label}',
      excludeSemantics: true,
      child: Center(
        child: Container(
          key: mark == null ? null : Key('dot-$date'),
          width: 32,
          height: 32,
          margin: const EdgeInsets.symmetric(vertical: 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill?.$1,
            borderRadius: BorderRadius.circular(10),
            border: isToday && fill == null
                ? Border.all(color: colors.ink(colors.accent), width: 1.5)
                : null,
          ),
          child: Text(
            '$day',
            style: MdType.bodyS.copyWith(
              color:
                  fill?.$2 ??
                  (isToday ? colors.ink(colors.accent) : colors.text),
              fontWeight: isToday || fill != null
                  ? FontWeight.w800
                  : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.mark,
    required this.showNote,
    required this.colors,
  });
  final DayMark mark;
  final bool showNote;
  final MdColors colors;

  @override
  Widget build(BuildContext context) {
    final note = mark.notes;
    return MdCard(
      key: Key('day-${mark.date}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  longDate(mark.date),
                  style: MdType.body.copyWith(color: colors.text),
                ),
              ),
              MdPill(
                label: mark.label,
                tone: switch (mark.tone) {
                  DayTone.good => MdPillTone.ok,
                  DayTone.mid => MdPillTone.caution,
                  DayTone.bad => MdPillTone.warn,
                  DayTone.neutral => MdPillTone.neutral,
                },
              ),
            ],
          ),
          if (showNote && note != null && note.isNotEmpty) ...[
            const SizedBox(height: MdSpace.s1),
            Text(
              monthTeacherNote,
              style: MdType.caption.copyWith(color: colors.textMuted),
            ),
            Text(
              note,
              key: Key('note-${mark.date}'),
              style: MdType.bodyS.copyWith(color: colors.text),
            ),
          ],
          for (final (caption, words) in mark.words) ...[
            const SizedBox(height: MdSpace.s1),
            Text(
              caption,
              style: MdType.caption.copyWith(color: colors.textMuted),
            ),
            SizedBox(
              width: double.infinity,
              child: MdReadText(
                words,
                style: MdType.bodyS.copyWith(color: colors.text),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
