import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../core/marks_text.dart';

/// How the marks are going: the last graded exams on a 0-100 scale, with the newest one named above the line and set
/// against the one before it. Touching the line names the exam nearest the finger instead.
///
/// Time runs left to right with the day written under each end. A chart is not mirrored with the text around it: a
/// student who is getting better has to look like a line going up, and the dates settle it for anybody who reads it the
/// other way.
class TrendChart extends StatefulWidget {
  const TrendChart({super.key, required this.points});

  /// Oldest first; every one has a percent.
  final List<TrendPoint> points;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  int? _picked;

  @override
  void didUpdateWidget(TrendChart old) {
    super.didUpdateWidget(old);
    if (old.points.length != widget.points.length) _picked = null;
  }

  List<num> get _percents => [for (final p in widget.points) p.percent!];

  void _pick(Offset at, Size size) {
    final pts = TrendPainter.pointsFor(_percents, size);
    var best = 0;
    for (var i = 1; i < pts.length; i++) {
      if ((pts[i].dx - at.dx).abs() < (pts[best].dx - at.dx).abs()) best = i;
    }
    setState(() => _picked = best);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final points = widget.points;
    if (points.isEmpty) {
      return SizedBox(
        height: 120,
        child: Center(
          child: Text(
            examsTrendEmpty,
            style: MdType.body.copyWith(color: c.textMuted),
          ),
        ),
      );
    }
    final percents = _percents;
    final i = _picked ?? points.length - 1;
    final days = [
      for (final p in points) p.date == null ? '' : dayMonth(p.date!),
    ];
    final ends = MdType.caption.copyWith(color: c.textMuted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Named(
          title: points[i].title,
          day: days[i],
          percent: percents[i],
          before: i == 0 ? null : percents[i - 1],
          newest: i == points.length - 1,
        ),
        const SizedBox(height: MdSpace.s3),
        Semantics(
          label:
              '$examsTrendTitle: ${percents.map((p) => '${percentLabel(p)}%').join('، ')}',
          child: ExcludeSemantics(
            child: LayoutBuilder(
              builder: (context, box) {
                final size = Size(box.maxWidth, 140);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _pick(d.localPosition, size),
                  child: CustomPaint(
                    key: const Key('trend-paint'),
                    size: size,
                    painter: TrendPainter(
                      percents: percents,
                      picked: i,
                      line: c.exam,
                      grid: c.hairline,
                      label: c.textMuted,
                      ring: c.surface,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (days.first.isNotEmpty)
          // The days stand under the ends of the line, which is not mirrored.
          Directionality(
            textDirection: TextDirection.ltr,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(
                start: TrendPainter.left - 8,
              ),
              child: Row(
                mainAxisAlignment: points.length == 1
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.spaceBetween,
                children: [
                  for (final (key, day) in [
                    ('trend-first', days.first),
                    if (points.length > 1) ('trend-last', days.last),
                  ])
                    Text(
                      day,
                      key: Key(key),
                      textDirection: TextDirection.rtl,
                      style: ends,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The exam the chart is speaking of: its name and day, its percent, and how it stands to the one before.
class _Named extends StatelessWidget {
  const _Named({
    required this.title,
    required this.day,
    required this.percent,
    required this.before,
    required this.newest,
  });

  final String title;
  final String day;
  final num percent;
  final num? before;
  final bool newest;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final change = before == null ? null : percent - before!;
    final (icon, tone, text) = switch (change) {
      null => (null, c.textMuted, null),
      0 => (Icons.remove_rounded, c.textMuted, examsTrendSame),
      > 0 => (
        Icons.arrow_upward_rounded,
        c.ok,
        examsTrendUp(percentLabel(change)),
      ),
      _ => (
        Icons.arrow_downward_rounded,
        c.warn,
        examsTrendDown(percentLabel(-change)),
      ),
    };
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [if (newest) examsTrendNewest, title].join(': '),
                key: const Key('trend-title'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              if (text != null)
                Row(
                  children: [
                    Icon(icon, size: 16, color: tone),
                    const SizedBox(width: MdSpace.s1),
                    Flexible(
                      child: Text(
                        text,
                        key: const Key('trend-change'),
                        style: MdType.caption.copyWith(color: c.textMuted),
                      ),
                    ),
                  ],
                )
              else if (day.isNotEmpty)
                Text(day, style: MdType.caption.copyWith(color: c.textMuted)),
            ],
          ),
        ),
        const SizedBox(width: MdSpace.s3),
        Text(
          '${percentLabel(percent)}%',
          key: const Key('trend-percent'),
          style: MdType.headline.copyWith(color: c.text),
        ),
      ],
    );
  }
}

class TrendPainter extends CustomPainter {
  TrendPainter({
    required this.percents,
    required this.picked,
    required this.line,
    required this.grid,
    required this.label,
    required this.ring,
  });

  final List<num> percents;

  /// The exam that is named above the chart.
  final int picked;
  final Color line;
  final Color grid;
  final Color label;
  final Color ring;

  /// Room for the numbers of the scale.
  static const left = 36.0;
  static const _pad = 10.0;

  /// The plotted point of each percent inside [size]: oldest first, left to right, 0 at the bottom, 100 at the top;
  /// clamped.
  static List<Offset> pointsFor(List<num> percents, Size size) {
    final w = size.width - left - _pad;
    final h = size.height - 2 * _pad;
    return [
      for (var i = 0; i < percents.length; i++)
        Offset(
          left + (percents.length == 1 ? w / 2 : w * i / (percents.length - 1)),
          _pad + h * (1 - percents[i].clamp(0, 100) / 100),
        ),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final v in const [0, 50, 100]) {
      final y = _pad + (size.height - 2 * _pad) * (1 - v / 100);
      canvas.drawLine(Offset(left, y), Offset(size.width - _pad, y), gridPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: '$v',
          style: MdType.caption.copyWith(color: label),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(left - 8 - tp.width, y - tp.height / 2));
    }
    final pts = pointsFor(percents, size);
    final at = pts[picked];
    canvas.drawLine(
      at,
      Offset(at.dx, size.height - _pad),
      Paint()
        ..color = line.withValues(alpha: 0.35)
        ..strokeWidth = 1.5,
    );
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    for (var i = 0; i < pts.length; i++) {
      final r = i == picked ? 7.0 : 4.0;
      canvas.drawCircle(pts[i], r + 2, Paint()..color = ring);
      canvas.drawCircle(pts[i], r, Paint()..color = line);
    }
  }

  @override
  bool shouldRepaint(TrendPainter old) =>
      old.percents != percents ||
      old.picked != picked ||
      old.line != line ||
      old.grid != grid ||
      old.label != label ||
      old.ring != ring;
}
