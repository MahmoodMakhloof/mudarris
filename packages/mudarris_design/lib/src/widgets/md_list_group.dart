import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// One card around a list of rows, with a hairline between them. An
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
    final c = MdColors.of(context);
    const r = Radius.circular(MdRadius.lg);
    final radius = BorderRadius.vertical(
      top: first ? r : Radius.zero,
      bottom: last ? r : Radius.zero,
    );
    final line = BorderSide(color: c.hairline);
    return CustomPaint(
      foregroundPainter: _EdgePainter(
        side: line,
        radius: radius,
        first: first,
        last: last,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: c.surface,
          child: _InGroup(child: child),
        ),
      ),
    );
  }
}

/// The outline of the card along one row: sides always, top on the first,
/// bottom (or the divider) on every row.
class _EdgePainter extends CustomPainter {
  const _EdgePainter({
    required this.side,
    required this.radius,
    required this.first,
    required this.last,
  });

  final BorderSide side;
  final BorderRadius radius;
  final bool first;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = side.toPaint();
    final w = size.width - 0.5, h = size.height - 0.5;
    final t = first ? radius.topLeft.x : 0.0;
    final b = last ? radius.bottomLeft.x : 0.0;
    final path = Path();
    if (first) {
      path
        ..moveTo(0.5, t)
        ..arcToPoint(Offset(t, 0.5), radius: Radius.circular(t))
        ..lineTo(size.width - t, 0.5)
        ..arcToPoint(Offset(w, t), radius: Radius.circular(t));
    } else {
      path.moveTo(w, 0);
    }
    path
      ..moveTo(0.5, t)
      ..lineTo(0.5, last ? size.height - b : size.height)
      ..moveTo(w, t)
      ..lineTo(w, last ? size.height - b : size.height);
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
    } else {
      path
        ..moveTo(0, h)
        ..lineTo(size.width, h);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.side != side || old.first != first || old.last != last;
}

class _InGroup extends InheritedWidget {
  const _InGroup({required super.child});

  @override
  bool updateShouldNotify(_InGroup old) => false;
}
