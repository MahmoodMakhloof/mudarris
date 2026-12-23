import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// One choice of an [MdToggle].
@immutable
class MdToggleOption {
  const MdToggleOption({
    this.key,
    required this.icon,
    required this.label,
    required this.fill,
    required this.on,
  });

  final Key? key;
  final IconData icon;

  /// The state in words, for screen readers and the tooltip.
  final String label;
  final Color fill;
  final Color on;
}

/// A track of icon buttons with a thumb that slides to the chosen one and
/// takes its colour, e.g. present, late, absent. [index] null: none chosen.
class MdToggle extends StatelessWidget {
  const MdToggle({
    super.key,
    required this.options,
    required this.index,
    required this.onTap,
  });

  final List<MdToggleOption> options;
  final int? index;

  /// Null disables the whole track without dimming the chosen state.
  final ValueChanged<int>? onTap;

  static const _cell = Size(41, 40);
  static const _pad = 3.0;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final chosen = index == null ? null : options[index!];
    const time = Duration(milliseconds: 280);
    return Container(
      width: _cell.width * options.length + 2 * _pad,
      height: _cell.height + 2 * _pad,
      padding: const EdgeInsets.all(_pad),
      decoration: BoxDecoration(
        color: c.surfaceSunken,
        borderRadius: BorderRadius.circular(MdRadius.lg),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            AnimatedPositionedDirectional(
              duration: mdDuration(context, time),
              curve: const Cubic(0.3, 1.25, 0.5, 1),
              start: _cell.width * (index ?? 0),
              top: 0,
              bottom: 0,
              width: _cell.width,
              child: AnimatedScale(
                scale: chosen == null ? 0.6 : 1,
                duration: mdDuration(context, time),
                child: AnimatedOpacity(
                  opacity: chosen == null ? 0 : 1,
                  duration: mdDuration(context, MdMotion.fast),
                  child: AnimatedContainer(
                    duration: mdDuration(context, time),
                    decoration: BoxDecoration(
                      color: chosen?.fill ?? c.idle,
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (final (i, o) in options.indexed)
                  Semantics(
                    button: true,
                    selected: i == index,
                    label: o.label,
                    child: InkWell(
                      key: o.key,
                      borderRadius: BorderRadius.circular(11),
                      onTap: onTap == null ? null : () => onTap!(i),
                      child: SizedBox.fromSize(
                        size: _cell,
                        child: Icon(
                          o.icon,
                          size: 21,
                          color: i == index ? o.on : c.textMuted,
                        ),
                      ),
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
