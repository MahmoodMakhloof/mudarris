import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// A block of one solid colour from edge to edge, like an hour of the day on the website. It takes a [section]'s colour,
/// or a group's or teacher's [color], and what is inside it reads on that colour. An `MdCard` inside stays white paper.
///
/// [overlap] is a card that hangs off the lower edge.
class MdBand extends StatelessWidget {
  const MdBand({
    super.key,
    this.section = MdSection.home,
    this.color,
    this.on = const Color(0xFFFFFFFF),
    this.padding = const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 20),
    this.child,
    this.overlap,
    this.onTap,
  });

  final MdSection section;
  final Color? color;
  final Color on;
  final EdgeInsetsDirectional padding;
  final Widget? child;
  final Widget? overlap;
  final VoidCallback? onTap;

  static const _hang = 34.0;

  @override
  Widget build(BuildContext context) {
    final page = MdColors.of(context).paper;
    final (fill, ink) = color == null ? page.solid(section) : (color!, on);
    final time = mdDuration(context, const Duration(milliseconds: 450));
    Widget body = Padding(
      padding: padding,
      child: SizedBox(width: double.infinity, child: child),
    );
    if (onTap != null) body = InkWell(onTap: onTap, child: body);
    body = MdOnSolid(fill: fill, on: ink, child: body);
    if (overlap == null) {
      return AnimatedContainer(duration: time, color: fill, child: body);
    }
    return Stack(
      children: [
        Positioned.fill(
          bottom: _hang,
          child: AnimatedContainer(duration: time, color: fill),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            body,
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
              child: overlap,
            ),
          ],
        ),
      ],
    );
  }
}

/// Gives [child] the colours that read on the solid [fill] under it. It paints nothing itself.
class MdOnSolid extends StatelessWidget {
  const MdOnSolid({
    super.key,
    required this.fill,
    required this.on,
    required this.child,
  });

  final Color fill;
  final Color on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).onSolid(fill, on);
    return Theme(
      data: Theme.of(context).copyWith(
        extensions: <ThemeExtension<dynamic>>[c],
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(foregroundColor: on),
        ),
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: on),
        child: DefaultTextStyle.merge(
          style: MdType.body.copyWith(color: on),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

/// The hour in figures you can read across the room, with the part of the day beside it.
class MdClock extends StatelessWidget {
  const MdClock(this.time, {super.key, this.part, this.size});

  /// `5:00`
  final String time;

  /// `العصر`
  final String? part;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final big = MdType.clock.copyWith(
      color: c.text,
      fontSize: size,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(time, maxLines: 1, textScaler: TextScaler.noScaling, style: big),
          if (part != null) ...[
            const SizedBox(width: 12),
            Text(
              part!,
              maxLines: 1,
              textScaler: TextScaler.noScaling,
              style: MdType.titleL.copyWith(
                color: c.text,
                fontSize: (size ?? big.fontSize!) * 0.25,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One block of an [MdStrip].
@immutable
class MdStripItem {
  const MdStripItem({
    this.key,
    required this.top,
    required this.label,
    this.note,
    required this.color,
    this.on = const Color(0xFFFFFFFF),
    this.current = false,
    this.onTap,
  });

  final Key? key;

  /// The figure: an hour, a count, a mark.
  final String top;
  final String label;

  /// A second, quieter line.
  final String? note;
  final Color color;
  final Color on;

  /// Underlined: the one the page is about.
  final bool current;
  final VoidCallback? onTap;
}

/// Blocks of colour side by side with no gap, like the hours under the website's first page. They share the width, and
/// scroll sideways when there are too many. On arrival they unroll one after the other.
class MdStrip extends StatelessWidget {
  const MdStrip({
    super.key,
    required this.items,
    this.minWidth = 118,
    this.lines = 2,
  });

  final List<MdStripItem> items;
  final double minWidth;

  /// Lines of the label.
  final int lines;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth / items.length;
      final fits = width >= minWidth;
      final row = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, item) in items.indexed)
              SizedBox(
                width: fits ? width : minWidth,
                child: MdUnroll(
                  delay: Duration(milliseconds: 90 * i),
                  child: MdStripBlock(item, lines: lines),
                ),
              ),
          ],
        ),
      );
      return fits
          ? row
          : SingleChildScrollView(scrollDirection: Axis.horizontal, child: row);
    },
  );
}

/// One block of an [MdStrip], for a row that builds its blocks one by one.
class MdStripBlock extends StatelessWidget {
  const MdStripBlock(this.item, {super.key, this.lines = 1});

  final MdStripItem item;
  final int lines;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: item.color,
    child: MdOnSolid(
      fill: item.color,
      on: item.on,
      child: InkWell(
        key: item.key,
        onTap: item.onTap,
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 10, 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: item.current ? item.on : item.color,
                width: 4,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  item.top,
                  maxLines: 1,
                  style: MdType.titleL.copyWith(
                    color: item.on,
                    fontSize: 22,
                    height: 1.3,
                  ),
                ),
              ),
              Text(
                item.label,
                maxLines: lines,
                overflow: TextOverflow.ellipsis,
                style: MdType.caption.copyWith(
                  color: item.on,
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                ),
              ),
              if (item.note != null)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    item.note!,
                    maxLines: 1,
                    style: MdType.caption.copyWith(color: item.on, height: 1.4),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Uncovers [child] once, from the start edge, after [delay].
class MdUnroll extends StatelessWidget {
  const MdUnroll({super.key, required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  static const _time = Duration(milliseconds: 620);

  @override
  Widget build(BuildContext context) {
    if (mdReduceMotion(context)) return child;
    final all = delay + _time;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: all,
      curve: Interval(
        delay.inMicroseconds / all.inMicroseconds,
        1,
        curve: MdMotion.easing,
      ),
      builder: (context, t, child) =>
          ClipRect(clipper: t >= 1 ? null : _Unrolled(t, rtl), child: child),
      child: child,
    );
  }
}

class _Unrolled extends CustomClipper<Rect> {
  const _Unrolled(this.t, this.rtl);

  final double t;
  final bool rtl;

  @override
  Rect getClip(Size size) => rtl
      ? Rect.fromLTRB(size.width * (1 - t), 0, size.width, size.height)
      : Rect.fromLTRB(0, 0, size.width * t, size.height);

  @override
  bool shouldReclip(_Unrolled old) => old.t != t || old.rtl != rtl;
}

/// One total on a solid block: a large figure over a word, like the end of the day on the website.
class MdBlock extends StatelessWidget {
  const MdBlock({
    super.key,
    required this.value,
    required this.label,
    this.section = MdSection.home,
    this.color,
    this.on = const Color(0xFFFFFFFF),
    this.note,
    this.trailing,
    this.onTap,
    this.below,
    this.stretch = false,
  });

  final Widget value;
  final String label;
  final MdSection section;
  final Color? color;
  final Color on;
  final String? note;

  /// Beside the label, at the end: a state.
  final Widget? trailing;
  final VoidCallback? onTap;

  /// A bar or a chart under the words.
  final Widget? below;

  /// Takes the height of the block beside it (in an `IntrinsicHeight` row), with [below] at the foot.
  final bool stretch;

  @override
  Widget build(BuildContext context) {
    final (fill, ink) = color == null
        ? MdColors.of(context).paper.solid(section)
        : (color!, on);
    final radius = BorderRadius.circular(MdRadius.xxl);
    return AnimatedContainer(
      duration: mdDuration(context, const Duration(milliseconds: 450)),
      decoration: BoxDecoration(color: fill, borderRadius: radius),
      child: MdOnSolid(
        fill: fill,
        on: ink,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MdType.bodyS.copyWith(
                          color: ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 8),
                      trailing!,
                    ],
                  ],
                ),
                DefaultTextStyle.merge(
                  style: MdType.displayL.copyWith(color: ink, height: 1.35),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: value,
                  ),
                ),
                if (note != null)
                  Text(
                    note!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MdType.caption.copyWith(color: ink, height: 1.4),
                  ),
                if (below != null) ...[
                  if (stretch) const Spacer(),
                  const SizedBox(height: 10),
                  below!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
