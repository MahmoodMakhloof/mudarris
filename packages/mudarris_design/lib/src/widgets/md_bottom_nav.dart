import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// One destination of an [MdBottomNav].
@immutable
class MdNavItem {
  const MdNavItem({
    required this.icon,
    required this.label,
    this.section = MdSection.home,
  });

  final IconData icon;
  final String label;

  /// The part of the app it opens: the colour of its block.
  final MdSection section;
}

/// The app's bottom navigation: a strip like the hours on the website. A block of solid colour stands on the open page,
/// slides to the next one and takes its section's colour on the way.
class MdBottomNav extends StatelessWidget {
  const MdBottomNav({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.color,
    this.on = const Color(0xFFFFFFFF),
  });

  final List<MdNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  /// One colour for every block: a teacher's own, in the family app.
  final Color? color;
  final Color on;

  static const _curve = Cubic(0.3, 0.9, 0.3, 1);

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final (fill, ink) = color == null
        ? c.solid(items[index].section)
        : (color!, on);
    final n = items.length;
    final below = MediaQuery.paddingOf(context).bottom;
    final time = mdDuration(context, const Duration(milliseconds: 380));

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: ExcludeSemantics(
                child: AnimatedAlign(
                  duration: time,
                  curve: _curve,
                  alignment: AlignmentDirectional(
                    n < 2 ? 0 : -1 + 2 * index / (n - 1),
                    0,
                  ),
                  child: FractionallySizedBox(
                    widthFactor: 1 / n,
                    heightFactor: 1,
                    child: AnimatedContainer(duration: time, color: fill),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < n; i++)
                  Expanded(
                    child: _NavButton(
                      item: items[i],
                      selected: i == index,
                      color: i == index ? ink : c.textMuted,
                      below: below,
                      onTap: () => onChanged(i),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.color,
    required this.below,
    required this.onTap,
  });

  final MdNavItem item;
  final bool selected;
  final Color color;
  final double below;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsetsDirectional.only(top: 11, bottom: 10 + below),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(item.icon, size: 25, color: color),
            const SizedBox(height: 3),
            // Never cut: the names grow a little with large text, all alike, and the widest shrink to their block.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.12,
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    item.label,
                    maxLines: 1,
                    style: MdType.label.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
