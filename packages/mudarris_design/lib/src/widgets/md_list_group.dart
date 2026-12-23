import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_card.dart';

/// One sheet of paper around a list of rows, with a hairline between them. An
/// `MdListRow` inside drops its own border.
class MdListGroup extends StatelessWidget {
  const MdListGroup({super.key, required this.children});

  final List<Widget> children;

  /// Whether [context] is inside a group.
  static bool contains(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InGroup>() != null;

  /// Wraps row [index] of [count] so a lazy list looks like one group.
  static Widget item({
    required int index,
    required int count,
    required Widget child,
  }) => _GroupItem(first: index == 0, last: index == count - 1, child: child);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, w) in children.indexed)
        // The row's key stays on the row, where its owner looks for it.
        _GroupItem(first: i == 0, last: i == children.length - 1, child: w),
    ],
  );
}

class _GroupItem extends StatelessWidget {
  const _GroupItem({
    required this.first,
    required this.last,
    required this.child,
  });

  final bool first;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final c = outer.paper;
    const r = Radius.circular(MdRadius.paper);
    final radius = BorderRadius.vertical(
      top: first ? r : Radius.zero,
      bottom: last ? r : Radius.zero,
    );
    return DecoratedBox(
      // One shadow for the whole sheet: rows in the middle would shade their neighbours.
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: last ? mdPaperShadow(outer) : null,
      ),
      child: CustomPaint(
        foregroundPainter: _EdgePainter(
          line: c.hairline,
          radius: radius,
          first: first,
          last: last,
          outline: c.isDark,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: ColoredBox(
            color: c.surface,
            child: _InGroup(child: MdOnPaper(child: child)),
          ),
        ),
      ),
    );
  }
}

/// The divider under every row but the last, which starts where the words do; in the dark theme, where paper casts no
/// shadow, also the outline of the sheet.
class _EdgePainter extends CustomPainter {
  const _EdgePainter({
    required this.line,
    required this.radius,
    required this.first,
    required this.last,
    required this.outline,
  });

  final Color line;
  final BorderRadius radius;
  final bool first;
  final bool last;
  final bool outline;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = line
      ..style = PaintingStyle.stroke;
    final w = size.width - 0.5, h = size.height - 0.5;
    if (!last) canvas.drawLine(Offset(16, h), Offset(w - 15.5, h), paint);
    if (!outline) return;
    final t = first ? radius.topLeft.x : 0.0;
    final b = last ? radius.bottomLeft.x : 0.0;
    final path = Path()
      ..moveTo(0.5, t)
      ..lineTo(0.5, size.height - b)
      ..moveTo(w, t)
      ..lineTo(w, size.height - b);
    if (first) {
      path
        ..moveTo(0.5, t)
        ..arcToPoint(Offset(t, 0.5), radius: Radius.circular(t))
        ..lineTo(size.width - t, 0.5)
        ..arcToPoint(Offset(w, t), radius: Radius.circular(t));
    }
    if (last) {
      path
        ..moveTo(0.5, size.height - b)
        ..arcToPoint(Offset(b, h), radius: Radius.circular(b), clockwise: false)
        ..lineTo(size.width - b, h)
        ..arcToPoint(
          Offset(w, size.height - b),
          radius: Radius.circular(b),
          clockwise: false,
        );
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.line != line ||
      old.first != first ||
      old.last != last ||
      old.outline != outline;
}

class _InGroup extends InheritedWidget {
  const _InGroup({required super.child});

  @override
  bool updateShouldNotify(_InGroup old) => false;
}
