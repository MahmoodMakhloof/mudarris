import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// One part of an [MdStackedBar].
typedef MdSegment = ({num value, Color color});

/// A bar split into coloured parts that grow and shrink as counts change, e.g.
/// paid, part paid and unpaid. Empty parts take no room.
class MdStackedBar extends StatelessWidget {
  const MdStackedBar({
    super.key,
    required this.segments,
    this.height = 14,
    this.semanticsLabel,
  });

  final List<MdSegment> segments;
  final double height;

  /// What the bar shows, in words. Colour alone never carries it.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final values = [for (final e in segments) math.max(0, e.value).toDouble()];
    final total = values.fold<double>(0, (s, v) => s + v);
    return Semantics(
      label: semanticsLabel,
      image: semanticsLabel != null,
      child: TweenAnimationBuilder<List<double>>(
        tween: _ListTween(
          end: [for (final v in values) total == 0 ? 0.0 : v / total],
        ),
        duration: mdDuration(context, const Duration(milliseconds: 800)),
        curve: MdMotion.easing,
        builder: (context, shares, _) => CustomPaint(
          size: Size(double.infinity, height),
          painter: _StackPainter(
            shares: shares,
            colors: [for (final e in segments) e.color],
            track: MdColors.of(context).surfaceSunken,
            rtl: Directionality.of(context) == TextDirection.rtl,
          ),
        ),
      ),
    );
  }
}

/// Moves every share at once, so the parts always fill the bar exactly.
class _ListTween extends Tween<List<double>> {
  _ListTween({required List<double> super.end});

  @override
  List<double> lerp(double t) {
    final a = begin ?? end!, b = end!;
    return [
      for (var i = 0; i < b.length; i++)
        (i < a.length ? a[i] : 0) * (1 - t) + b[i] * t,
    ];
  }
}

class _StackPainter extends CustomPainter {
  const _StackPainter({
    required this.shares,
    required this.colors,
    required this.track,
    required this.rtl,
  });

  final List<double> shares;
  final List<Color> colors;
  final Color track;
  final bool rtl;

  static const _gap = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    // A gap opens and closes with the part after it.
    var first = true;
    final gaps = <double>[];
    for (final s in shares) {
      gaps.add(s <= 0 || first ? 0 : _gap * math.min(1, s * 30));
      if (s > 0) first = false;
    }
    if (first) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, r),
        Paint()..color = track,
      );
      return;
    }
    final room = size.width - gaps.fold<double>(0, (s, g) => s + g);
    var x = 0.0;
    for (var i = 0; i < shares.length; i++) {
      x += gaps[i];
      final w = room * shares[i];
      if (w > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(rtl ? size.width - x - w : x, 0, w, size.height),
            r,
          ),
          Paint()..color = colors[i],
        );
      }
      x += w;
    }
  }

  @override
  bool shouldRepaint(_StackPainter old) => true;
}

/// A thin 0..1 bar that fills from the start edge.
class MdProgressBar extends StatelessWidget {
  const MdProgressBar({
    super.key,
    required this.value,
    this.color,
    this.track,
    this.height = 12,
  });

  final double value;
  final Color? color;
  final Color? track;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final radius = BorderRadius.circular(height / 2);
    final v = value.clamp(0, 1).toDouble();
    return Semantics(
      value: '${(v * 100).round()}%',
      child: Container(
        height: height,
        alignment: AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: track ?? c.surfaceSunken,
          borderRadius: radius,
        ),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: v),
          duration: mdDuration(context, const Duration(milliseconds: 700)),
          curve: MdMotion.easing,
          builder: (context, t, _) => FractionallySizedBox(
            widthFactor: t,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color ?? c.primary,
                borderRadius: radius,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One column of an [MdColumnChart].
typedef MdColumn = ({String label, double fraction, String? value});

/// A small column chart. The last column is the solid [color]; earlier ones are
/// its tint, so the eye lands on the latest result. A name takes two lines: cut
/// at one, «امتحان الشهر» and «امتحان الباب الأول» read the same.
class MdColumnChart extends StatelessWidget {
  const MdColumnChart({
    super.key,
    required this.columns,
    required this.color,
    this.height = 120,
    this.semanticsLabel,
  });

  final List<MdColumn> columns;
  final Color color;
  final double height;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final soft = Color.alphaBlend(color.withValues(alpha: 0.42), c.surface);
    return Semantics(
      label: semanticsLabel,
      image: true,
      excludeSemantics: semanticsLabel != null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, col) in columns.indexed)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: 4,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (col.value != null)
                          Text(
                            col.value!,
                            maxLines: 1,
                            style: MdType.caption.copyWith(
                              color: i == columns.length - 1
                                  ? c.ink(color)
                                  : c.textMuted,
                              fontWeight: i == columns.length - 1
                                  ? FontWeight.w800
                                  : FontWeight.w400,
                            ),
                          ),
                        const SizedBox(height: 3),
                        TweenAnimationBuilder<double>(
                          tween: Tween(
                            begin: 0,
                            end: col.fraction.clamp(0.02, 1).toDouble(),
                          ),
                          duration: mdDuration(
                            context,
                            Duration(milliseconds: 420 + 60 * i),
                          ),
                          curve: MdMotion.easing,
                          builder: (context, t, _) => Container(
                            height: height * t,
                            decoration: BoxDecoration(
                              color: i == columns.length - 1 ? color : soft,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(6),
                              ),
                            ),
                          ),
                        ),
                        Container(height: 1, color: c.hairline),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.12,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final col in columns)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: 2,
                      ),
                      child: Text(
                        col.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: MdType.label.copyWith(
                          color: c.textMuted,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
