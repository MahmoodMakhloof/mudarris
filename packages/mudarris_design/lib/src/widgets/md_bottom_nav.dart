import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// One destination of an [MdBottomNav].
@immutable
class MdNavItem {
  const MdNavItem({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// The app's bottom navigation bar. The active item is in the accent colour,
/// under a short bar that slides from item to item.
class MdBottomNav extends StatelessWidget {
  const MdBottomNav({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.color,
  });

  final List<MdNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  /// The active colour; the primary green by default.
  final Color? color;

  static const _curve = Cubic(0.3, 0.9, 0.3, 1);

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final active = color == null ? c.primaryText : c.ink(color!);
    final n = items.length;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              Row(
                children: [
                  for (var i = 0; i < n; i++)
                    Expanded(
                      child: _NavButton(
                        item: items[i],
                        selected: i == index,
                        color: i == index ? active : c.textMuted,
                        onTap: () => onChanged(i),
                      ),
                    ),
                ],
              ),
              PositionedDirectional(
                top: 0,
                start: 0,
                end: 0,
                child: IgnorePointer(
                  child: AnimatedAlign(
                    duration: mdDuration(
                      context,
                      const Duration(milliseconds: 340),
                    ),
                    curve: _curve,
                    alignment: AlignmentDirectional(
                      n < 2 ? 0 : -1 + 2 * index / (n - 1),
                      -1,
                    ),
                    child: FractionallySizedBox(
                      widthFactor: 1 / n,
                      child: Center(
                        child: AnimatedContainer(
                          duration: mdDuration(context, MdMotion.base),
                          width: 36,
                          height: 3,
                          decoration: BoxDecoration(
                            color: active,
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(3),
                            ),
                          ),
                        ),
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
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final MdNavItem item;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(top: 11, bottom: 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: selected ? 1 : 0),
                duration: mdDuration(context, MdMotion.base),
                curve: const Cubic(0.3, 1.5, 0.5, 1),
                builder: (context, t, child) =>
                    Transform.scale(scale: 1 + 0.08 * t, child: child),
                child: Icon(item.icon, size: 23, color: color),
              ),
              const SizedBox(height: 4),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MdType.label.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
