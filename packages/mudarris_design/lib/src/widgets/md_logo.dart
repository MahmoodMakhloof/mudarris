import 'package:flutter/widgets.dart';

import '../logo.g.dart';
import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';
import 'md_mark.dart';

/// The full logo: the tile, then the word «مدرّس» beside it.
///
/// [onDark] is for green or dark grounds: a white tile and white letters.
/// [animate] draws the mark, then brings in the word.
class MdLogo extends StatelessWidget {
  const MdLogo({
    super.key,
    this.height = 40,
    this.onDark = false,
    this.animate = false,
  });

  /// The height of the tile.
  final double height;
  final bool onDark;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final dark = onDark || MdColors.of(context).isDark;
    final wordHeight = height / 1.12;
    Widget word = CustomPaint(
      size: Size(wordHeight * mdWordRatio, wordHeight),
      painter: _WordPainter(
        letters: dark ? MdPalette.paper : MdPalette.ink,
        shadda: dark ? MdPalette.greenLight : MdPalette.green,
      ),
    );
    if (animate && !mdReduceMotion(context)) {
      word = TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1100),
        curve: const Interval(0.45, 1, curve: MdMotion.easing),
        builder: (context, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(
              14 *
                  (1 - t) *
                  (Directionality.of(context) == TextDirection.rtl ? 1 : -1),
              0,
            ),
            child: child,
          ),
        ),
        child: word,
      );
    }
    return Semantics(
      label: 'مدرّس',
      image: true,
      child: Row(
        // The tile is always on the right of the word, as in the logo.
        textDirection: TextDirection.rtl,
        mainAxisSize: MainAxisSize.min,
        children: [
          MdMark(size: height, tile: true, inverted: onDark, animate: animate),
          SizedBox(width: wordHeight * 0.24),
          word,
        ],
      ),
    );
  }
}

class _WordPainter extends CustomPainter {
  const _WordPainter({required this.letters, required this.shadda});

  final Color letters;
  final Color shadda;

  static final Path _letters = _parse(mdWordPath);
  static final Path _shadda = _parse(mdWordShaddaPath);

  /// Absolute M/L/Z only, which is all the generator writes.
  static Path _parse(String d) {
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final ring in d.split('Z')) {
      final n = [
        for (final m in RegExp(r'-?\d+(?:\.\d+)?').allMatches(ring))
          double.parse(m[0]!),
      ];
      if (n.isEmpty) continue;
      path.addPolygon([
        for (var i = 0; i + 1 < n.length; i += 2) Offset(n[i], n[i + 1]),
      ], true);
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / mdWordHeight);
    canvas
      ..drawPath(_letters, Paint()..color = letters)
      ..drawPath(_shadda, Paint()..color = shadda);
  }

  @override
  bool shouldRepaint(_WordPainter old) =>
      old.letters != letters || old.shadda != shadda;
}
