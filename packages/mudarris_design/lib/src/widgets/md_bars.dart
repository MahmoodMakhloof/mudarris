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
    this.height = 10,
    this.semanticsLabel,
  });

  final List<MdSegment> segments;
  final double height;

  /// What the bar shows, in words. Colour alone never carries it.
  final String? semanticsLabel;

  static const _gap = 3.0;

  @override
  Widget build(BuildContext context) {
    final total = segments.fold<num>(0, (s, e) => s + math.max(0, e.value));
    final track = MdColors.of(context).surfaceSunken;
    return Semantics(
      label: semanticsLabel,
      image: semanticsLabel != null,
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, box) {
            final shown = segments.where((e) => e.value > 0).length;
            final room = box.maxWidth - _gap * math.max(0, shown - 1);
            if (total <= 0 || room <= 0) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: track,
                  borderRadius: BorderRadius.circular(height / 2),
                ),
              );
            }
            var seen = 0;
            return Row(
              children: [
                for (final e in segments)
                  _Grow(
                    width: e.value <= 0 ? 0 : room * e.value / total,
                    color: e.color,
                    radius: height / 2,
                    gap: e.value > 0 && ++seen < shown ? _gap : 0,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Grow extends StatelessWidget {
  const _Grow({
    required this.width,
    required this.color,
    required this.radius,
    required this.gap,
  });

  final double width;
  final Color color;
  final double radius;
  final double gap;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: width),
    duration: mdDuration(context, const Duration(milliseconds: 800)),
    curve: MdMotion.easing,
    builder: (context, w, _) => Container(
      width: w,
      margin: EdgeInsetsDirectional.only(end: gap),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    ),
  );
}

/// A thin 0..1 bar that fills from the start edge.
class MdProgressBar extends StatelessWidget {
  const MdProgressBar({
    super.key,
    required this.value,
    this.color,
    this.track,
    this.height = 8,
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
/// its tint, so the eye lands on the latest result.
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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (i, col) in columns.indexed)
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 4),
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
                              ? FontWeight.w700
                              : FontWeight.w500,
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
                    const SizedBox(height: 5),
                    Text(
                      col.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MdType.label.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
