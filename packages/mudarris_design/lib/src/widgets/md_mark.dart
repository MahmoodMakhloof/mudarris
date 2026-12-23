import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// The «مدرّس» mark: مـ, a ring on its line, the opening letter of the name.
///
/// The numbers are `MARK_STROKES` and `TILE` of `packages/brand` (a test keeps
/// them equal). [tile] puts the white mark on the green tile, as in the app
/// icon; without it the mark takes [color] or the primary green. [animate]
/// draws it once, the way a pen would: the ring, then the line.
class MdMark extends StatefulWidget {
  const MdMark({
    super.key,
    this.size = 24,
    this.tile = false,
    this.color,
    this.animate = false,
    this.inverted = false,
  });

  final double size;
  final bool tile;
  final Color? color;
  final bool animate;

  /// A white tile with the green mark, for green or dark grounds.
  final bool inverted;

  @override
  State<MdMark> createState() => _MdMarkState();
}

class _MdMarkState extends State<MdMark> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    value: 1,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.animate && !mdReduceMotion(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: widget.size,
        child: CustomPaint(
          painter: _MarkPainter(
            progress: CurvedAnimation(parent: _c, curve: Curves.easeInOutCubic),
            tile: widget.tile
                ? (widget.inverted ? MdPalette.paper : MdPalette.green)
                : null,
            color:
                widget.color ??
                (widget.tile
                    ? (widget.inverted ? MdPalette.green : MdPalette.paper)
                    : c.primaryText),
          ),
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.progress, required this.color, this.tile})
    : super(repaint: progress);

  final Animation<double> progress;
  final Color color;
  final Color? tile;

  static const ring = (cx: 60.0, cy: 47.0, r: 16.75);
  static const line = (x0: 60.0, x1: 14.0, y: 63.75);
  static const stroke = 14.5;
  static const tileRadius = 22.5;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100, size.height / 100);
    if (tile case final t?) {
      canvas.drawRRect(
        RRect.fromLTRBR(0, 0, 100, 100, const Radius.circular(tileRadius)),
        Paint()..color = t,
      );
    }
    // One pen path: around the ring from its foot, then out along the line.
    final path = Path()
      ..addArc(
        Rect.fromCircle(center: Offset(ring.cx, ring.cy), radius: ring.r),
        1.5707963,
        -6.2831,
      )
      ..moveTo(line.x0, line.y)
      ..lineTo(line.x1, line.y);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final t = progress.value;
    if (t >= 1) {
      canvas.drawPath(path, paint);
      return;
    }
    final parts = path.computeMetrics().toList();
    var left = parts.fold<double>(0, (s, ui.PathMetric m) => s + m.length) * t;
    for (final m in parts) {
      if (left <= 0) break;
      canvas.drawPath(
        m.extractPath(0, left < m.length ? left : m.length),
        paint,
      );
      left -= m.length;
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.color != color || old.tile != tile || old.progress != progress;
}
