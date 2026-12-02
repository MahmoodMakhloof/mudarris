import 'package:flutter/widgets.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// Tones of [MdPill]. Gold tones are for the one thing that matters on a row.
enum MdPillTone { neutral, ok, warn, gold, goldOutline, inverse }

/// A small rounded status label.
class MdPill extends StatelessWidget {
  const MdPill({
    super.key,
    required this.label,
    this.tone = MdPillTone.neutral,
  });

  final String label;
  final MdPillTone tone;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (
      Color? fill,
      Gradient? gradient,
      Color ink,
      Color? border,
    ) = switch (tone) {
      MdPillTone.neutral => (c.hairline, null, c.text, null),
      MdPillTone.ok => (c.okSoft, null, c.ok, null),
      MdPillTone.warn => (c.warnSoft, null, c.warn, null),
      MdPillTone.gold => (null, MdGradients.champagne, c.onGold, null),
      MdPillTone.goldOutline => (null, null, c.goldText, c.gold),
      MdPillTone.inverse => (c.surfaceInverse, null, c.onSurfaceInverse, null),
    };
    final strong = tone == MdPillTone.gold || tone == MdPillTone.inverse;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        gradient: gradient,
        borderRadius: BorderRadius.circular(MdRadius.pill),
        border: border == null ? null : Border.all(color: border),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: 10,
          vertical: 3,
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MdType.label.copyWith(
            color: ink,
            fontWeight: strong ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}
