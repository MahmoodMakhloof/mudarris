import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../../core/marks_text.dart';

/// The line of `trend[].percent`, oldest first, drawn on a 0-100 scale. Time
/// runs with the reading direction: right to left in the Arabic layout. The
/// numbers are Western digits. Ported from the parent app's `score_trend_chart.dart` without the
/// chart library: a [CustomPainter] on design tokens.
class TrendChart extends StatelessWidget {
  const TrendChart({super.key, required this.percents});

  final List<num> percents;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (percents.isEmpty) {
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
    return Semantics(
      label:
          '$examsTrendTitle: ${percents.map((p) => '${percentLabel(p)}%').join('، ')}',
      child: ExcludeSemantics(
        child: SizedBox(
          height: 160,
          child: CustomPaint(
            key: const Key('trend-paint'),
            size: Size.infinite,
            painter: TrendPainter(
              rtl: Directionality.of(context) == TextDirection.rtl,
              percents: percents,
              line: c.accent,
              grid: c.hairline,
              label: c.textMuted,
              high: c.ok,
              low: c.warn,
              dotRing: c.surface,
            ),
          ),
        ),
      ),
    );
  }
}

class TrendPainter extends CustomPainter {
  TrendPainter({
    this.rtl = false,
    required this.percents,
    required this.line,
    required this.grid,
    required this.label,
    required this.high,
    required this.low,
    required this.dotRing,
  });

  /// Time runs right to left, and the 0-100 axis sits on the right.
  final bool rtl;
  final List<num> percents;
  final Color line;
  final Color grid;
  final Color label;
  final Color high;
  final Color low;
  final Color dotRing;

  static const _left = 36.0;
  static const _pad = 10.0;

  /// The plotted point of each percent inside [size] (oldest first: left to
  /// right, or right to left when [rtl]; 0 at the bottom, 100 at the top;
  /// clamped).
  static List<Offset> pointsFor(
    List<num> percents,
    Size size, {
    bool rtl = false,
  }) {
    final w = size.width - _left - _pad;
    final h = size.height - 2 * _pad;
    return [
      for (var i = 0; i < percents.length; i++)
        Offset(
          _mirror(
            _left +
                (percents.length == 1 ? w / 2 : w * i / (percents.length - 1)),
            size,
            rtl,
          ),
          _pad + h * (1 - percents[i].clamp(0, 100) / 100),
        ),
    ];
  }

  static double _mirror(double x, Size size, bool rtl) =>
      rtl ? size.width - x : x;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final v in const [0, 50, 100]) {
      final y = _pad + (size.height - 2 * _pad) * (1 - v / 100);
      canvas.drawLine(
        Offset(_mirror(_left, size, rtl), y),
        Offset(_mirror(size.width - _pad, size, rtl), y),
        gridPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '$v',
          style: MdType.caption.copyWith(color: label),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final lx = rtl ? size.width - _left + 8 : _left - 8 - tp.width;
      tp.paint(canvas, Offset(lx, y - tp.height / 2));
    }
    final pts = pointsFor(percents, size, rtl: rtl);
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
      canvas.drawCircle(pts[i], 6, Paint()..color = dotRing);
      canvas.drawCircle(
        pts[i],
        4.5,
        Paint()..color = percents[i] >= 60 ? high : low,
      );
    }
  }

  @override
  bool shouldRepaint(TrendPainter old) =>
      old.rtl != rtl ||
      old.percents != percents ||
      old.line != line ||
      old.grid != grid ||
      old.label != label ||
      old.high != high ||
      old.low != low ||
      old.dotRing != dotRing;
}
