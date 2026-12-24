import 'dart:math';

import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// The camera with four corners around the card. On each scan ([pulse] grows)
/// the corners snap in: green when it was marked, red when it was refused.
class ScanFrame extends StatefulWidget {
  const ScanFrame({
    super.key,
    required this.child,
    required this.pulse,
    this.ok,
  });

  final Widget child;
  final int pulse;
  final bool? ok;

  @override
  State<ScanFrame> createState() => _ScanFrameState();
}

class _ScanFrameState extends State<ScanFrame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
      value: 1,
    );
  }

  @override
  void didUpdateWidget(ScanFrame old) {
    super.didUpdateWidget(old);
    if (old.pulse != widget.pulse && !mdReduceMotion(context)) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(MdRadius.xl),
      child: ColoredBox(
        color: MdPalette.ink,
        child: SizedBox(
          // Who was marked, and what he owes, stand under it without scrolling: a small phone has less of the camera.
          height: (MediaQuery.sizeOf(context).height * .3).clamp(200, 280),
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              IgnorePointer(
                child: CustomPaint(
                  painter: _Corners(
                    progress: _c,
                    result: widget.ok == null
                        ? null
                        : widget.ok!
                        ? MdPalette.greenLight
                        : c.warnFill,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Corners extends CustomPainter {
  _Corners({required this.progress, required this.result})
    : super(repaint: progress);

  final Animation<double> progress;
  final Color? result;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    // In fast, hold, then back out.
    final snap = t >= 1
        ? 0.0
        : t < 0.18
        ? Curves.easeOut.transform(t / 0.18)
        : t < 0.7
        ? 1.0
        : 1 - Curves.easeInOut.transform((t - 0.7) / 0.3);
    final side = min(190, size.height - 40) - 26 * snap;
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side * 1.2,
      height: side,
    );
    final paint = Paint()
      ..color = Color.lerp(MdPalette.paper, result ?? MdPalette.paper, snap)!
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    const arm = 30.0, r = 16.0;
    for (final (at, sx, sy) in [
      (box.topLeft, 1.0, 1.0),
      (box.topRight, -1.0, 1.0),
      (box.bottomLeft, 1.0, -1.0),
      (box.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(at.dx, at.dy + arm * sy)
          ..lineTo(at.dx, at.dy + r * sy)
          ..quadraticBezierTo(at.dx, at.dy, at.dx + r * sx, at.dy)
          ..lineTo(at.dx + arm * sx, at.dy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Corners old) => old.result != result;
}
