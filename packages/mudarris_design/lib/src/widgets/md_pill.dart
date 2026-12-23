import 'package:flutter/widgets.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// Tones of [MdPill].
///
/// [ok], [caution] and [warn] are states: done, part done or late, and missing.
/// [primary] marks the chosen one of a set; [soft] is a quiet green label.
enum MdPillTone { neutral, ok, caution, warn, info, soft, primary, inverse }

/// A small status label. State tones carry a dot in the solid state colour, so
/// the state shows by shape and word as well as by tint.
class MdPill extends StatelessWidget {
  const MdPill({
    super.key,
    required this.label,
    this.tone = MdPillTone.neutral,
    this.icon,
  });

  final String label;
  final MdPillTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (Color fill, Color ink, Color? dot) = switch (tone) {
      MdPillTone.neutral => (c.surfaceSunken, c.text, null),
      MdPillTone.ok => (c.okSoft, c.ok, c.ok),
      MdPillTone.caution => (c.cautionSoft, c.caution, c.cautionFill),
      MdPillTone.warn => (c.warnSoft, c.warn, c.warnFill),
      MdPillTone.info => (c.infoSoft, c.info, null),
      MdPillTone.soft => (c.primarySoft, c.primaryText, null),
      MdPillTone.primary => (c.primary, c.onPrimary, null),
      MdPillTone.inverse => (c.surfaceInverse, c.onSurfaceInverse, null),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(MdRadius.sm),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: 9,
          vertical: 4,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: ink),
              const SizedBox(width: 5),
            ] else if (dot != null) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MdType.label.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
