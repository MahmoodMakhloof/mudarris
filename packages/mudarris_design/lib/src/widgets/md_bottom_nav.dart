import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// One destination of an [MdBottomNav].
@immutable
class MdNavItem {
  const MdNavItem({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// The app's bottom navigation bar. The active item is onyx in light mode
/// and gold in dark mode, marked with a 4 px dot; the rest are muted.
class MdBottomNav extends StatelessWidget {
  const MdBottomNav({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
  });

  final List<MdNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  static const _dot = 4.0;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active = dark ? c.gold : c.text;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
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
          padding: const EdgeInsetsDirectional.only(top: 10, bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(item.icon, size: 22, color: color),
              const SizedBox(height: 2),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MdType.label.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
              const SizedBox(height: 3),
              Container(
                width: MdBottomNav._dot,
                height: MdBottomNav._dot,
                decoration: BoxDecoration(
                  color: selected ? color : const Color(0x00000000),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
