import 'package:flutter/widgets.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// The Mudarris shadda mark, drawn with a [CustomPainter].
///
/// Phase 0 placeholder: until Task 7 emits `mdShaddaPath` (the outlined
/// shadda from `packages/brand/assets/svg/shadda-gold.svg`) into
/// `tokens.g.dart`, the painter draws a circle in the same box.
class MdShaddaMark extends StatelessWidget {
  const MdShaddaMark({super.key, this.size = 24, this.gradient = true});

  final double size;

  /// Paints the champagne gradient; otherwise the solid gold token.
  final bool gradient;

  @override
  Widget build(BuildContext context) {
    final color = MdColors.of(context).gold;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _ShaddaPainter(gradient: gradient, color: color),
        ),
      ),
    );
  }
}

class _ShaddaPainter extends CustomPainter {
  const _ShaddaPainter({required this.gradient, required this.color});

  final bool gradient;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()..isAntiAlias = true;
    if (gradient) {
      paint.shader = MdGradients.champagne.createShader(rect);
    } else {
      paint.color = color;
    }
    // Placeholder until `mdShaddaPath` exists (Task 7).
    canvas.drawCircle(rect.center, size.shortestSide * 0.4, paint);
  }

  @override
  bool shouldRepaint(_ShaddaPainter old) =>
      old.gradient != gradient || old.color != color;
}
