import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// A filter chip. With a [color] it stands for one group or teacher: a square
/// of that colour, and the whole chip in it when [selected].
class MdChip extends StatelessWidget {
  const MdChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.color,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final fill = color ?? c.primary;
    const white = Color(0xFFFFFFFF);
    final on = color == null ? c.onPrimary : white;
    final radius = BorderRadius.circular(MdRadius.lg);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: AnimatedContainer(
            duration: mdDuration(context, const Duration(milliseconds: 220)),
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 15),
            decoration: BoxDecoration(
              color: selected ? fill : c.surface,
              border: Border.all(
                color: selected ? fill : c.outline,
                width: 1.5,
              ),
              borderRadius: radius,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (color != null) ...[
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: selected ? white : color,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  label,
                  maxLines: 1,
                  style: MdType.body.copyWith(
                    color: selected ? on : c.text,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Chips in one line that scrolls sideways, edge to edge.
class MdChipBar extends StatelessWidget {
  const MdChipBar({
    super.key,
    required this.children,
    this.padding = const EdgeInsetsDirectional.symmetric(horizontal: 16),
  });

  final List<Widget> children;
  final EdgeInsetsDirectional padding;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: padding,
    child: Row(
      children: [
        for (final (i, w) in children.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          w,
        ],
      ],
    ),
  );
}
