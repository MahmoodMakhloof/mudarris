import 'package:flutter/widgets.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// The Mudarris shadda mark, drawn with a [CustomPainter].
///
/// Paints [mdShaddaPath] (the outlined shadda from
/// `packages/brand/assets/svg/shadda-gold.svg`, generated into
/// `tokens.g.dart`), scaled to fit the square box and centred.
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

  /// [mdShaddaPath] parsed once; it is absolute M/L/Z in the 100×100 space.
  static final Path _shadda = _parse(mdShaddaPath);

  static Path _parse(String d) {
    final path = Path();
    final tokens = RegExp(r'[MLZ]|-?\d+(?:\.\d+)?').allMatches(d).map((m) => m[0]!);
    final it = tokens.iterator;
    String? op;
    double next() {
      if (!it.moveNext()) throw FormatException('mdShaddaPath: truncated', d);
      return double.parse(it.current);
    }

    while (it.moveNext()) {
      var t = it.current;
      if (t == 'M' || t == 'L' || t == 'Z') {
        op = t;
        if (t == 'Z') {
          path.close();
          continue;
        }
        if (!it.moveNext()) throw FormatException('mdShaddaPath: truncated', d);
        t = it.current;
      }
      final x = double.parse(t);
      final y = next();
      if (op == 'M') {
        path.moveTo(x, y);
        op = 'L';
      } else if (op == 'L') {
        path.lineTo(x, y);
      } else {
        throw FormatException('mdShaddaPath: unexpected number', d);
      }
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = _shadda.getBounds();
    final scale = size.width / bounds.width < size.height / bounds.height
        ? size.width / bounds.width
        : size.height / bounds.height;
    final matrix = Matrix4.identity()
      ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-bounds.center.dx, -bounds.center.dy, 0, 1);
    final path = _shadda.transform(matrix.storage);
    final paint = Paint()..isAntiAlias = true;
    if (gradient) {
      // Like SVG objectBoundingBox: the gradient spans the mark itself.
      paint.shader = MdGradients.champagne.createShader(path.getBounds());
    } else {
      paint.color = color;
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ShaddaPainter old) =>
      old.gradient != gradient || old.color != color;
}
