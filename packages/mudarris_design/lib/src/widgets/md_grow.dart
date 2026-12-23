import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';

/// Opens a page out of the card in [from]: a sheet of the card's [color] grows
/// into the page's header while [open] pushes the page underneath.
void mdGrowInto(
  BuildContext context, {
  required Color color,
  required VoidCallback open,
  double headerHeight = 132,
}) {
  final box = context.findRenderObject();
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (mdReduceMotion(context) || overlay == null || box is! RenderBox) {
    open();
    return;
  }
  final from = box.localToGlobal(Offset.zero) & box.size;
  final page = MdColors.of(context).bg;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Grow(
      from: from,
      color: color,
      page: page,
      headerHeight: headerHeight,
      onDone: () => entry
        ..remove()
        ..dispose(),
    ),
  );
  overlay.insert(entry);
  open();
}

class _Grow extends StatefulWidget {
  const _Grow({
    required this.from,
    required this.color,
    required this.page,
    required this.headerHeight,
    required this.onDone,
  });

  final Rect from;
  final Color color;
  final Color page;
  final double headerHeight;
  final VoidCallback onDone;

  @override
  State<_Grow> createState() => _GrowState();
}

class _GrowState extends State<_Grow> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  )..forward().whenComplete(widget.onDone);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final to = Rect.fromLTWH(
      0,
      0,
      media.size.width,
      widget.headerHeight + media.padding.top,
    );
    // The sheet covers the page's slide, arrives, then lifts off it.
    final cover = CurvedAnimation(
      parent: _c,
      curve: const Interval(0, 0.18, curve: Curves.easeOut),
    );
    final grow = CurvedAnimation(
      parent: _c,
      curve: const Interval(0, 0.75, curve: Cubic(0.25, 0.85, 0.25, 1)),
    );
    final lift = CurvedAnimation(parent: _c, curve: const Interval(0.72, 1));
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Opacity(
          opacity: 1 - lift.value,
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                  color: widget.page.withValues(alpha: cover.value),
                ),
              ),
              Positioned.fromRect(
                rect: Rect.lerp(widget.from, to, grow.value)!,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: widget.color,
                    borderRadius: BorderRadius.circular(16 * (1 - grow.value)),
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
