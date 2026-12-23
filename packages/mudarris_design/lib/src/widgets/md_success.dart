import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';

/// A tick that draws itself in a green circle: the thing was done.
class MdSuccessCheck extends StatelessWidget {
  const MdSuccessCheck({super.key, this.size = 72, this.onDone});

  final double size;

  /// Called when the tick is drawn and has been seen for a moment. Not called
  /// when motion is reduced: nothing is drawn over time then.
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: mdReduceMotion(context) ? 1 : 0, end: 1),
        duration: mdDuration(context, const Duration(milliseconds: 1000)),
        onEnd: onDone,
        builder: (context, t, _) => CustomPaint(
          size: Size.square(size),
          painter: _CheckPainter(
            (t / 0.62).clamp(0, 1).toDouble(),
            c.primary,
            c.onPrimary,
          ),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter(this.t, this.fill, this.ink);

  final double t;
  final Color fill;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    final pop = Curves.easeOutBack.transform((t / 0.45).clamp(0, 1).toDouble());
    canvas.drawCircle(
      size.center(Offset.zero),
      50 * s * pop,
      Paint()..color = fill,
    );
    final draw = const Interval(
      0.35,
      1,
      curve: Curves.easeOutCubic,
    ).transform(t);
    if (draw <= 0) return;
    final path = Path()
      ..moveTo(29 * s, 52 * s)
      ..lineTo(44 * s, 67 * s)
      ..lineTo(72 * s, 36 * s);
    final ui.PathMetric m = path.computeMetrics().first;
    canvas.drawPath(
      m.extractPath(0, m.length * draw),
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.t != t || old.fill != fill;
}
