import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_card.dart';
import 'md_gold_text.dart';
import 'md_pill.dart';

/// The onyx hero card for one key number: caption, a gold value, an optional
/// badge, progress bar and a start/end footer.
class MdStatCard extends StatelessWidget {
  const MdStatCard({
    super.key,
    required this.caption,
    required this.value,
    this.badge,
    this.progress,
    this.footerStart,
    this.footerEnd,
  });

  final String caption;
  final String value;
  final String? badge;

  /// 0..1. The bar fills from the start edge.
  final double? progress;
  final String? footerStart;
  final String? footerEnd;

  @override
  Widget build(BuildContext context) {
    return MdCard(
      inverse: true,
      padding: const EdgeInsetsDirectional.all(18),
      child: Builder(
        builder: (context) {
          final c = MdColors.of(context);
          final muted = MdType.caption.copyWith(color: c.textMuted);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(caption, style: muted),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: MdGoldText(value, style: MdType.displayL),
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 8),
                    MdPill(label: badge!),
                  ],
                ],
              ),
              if (progress != null) ...[
                const SizedBox(height: 12),
                _ProgressBar(
                  value: progress!.clamp(0, 1).toDouble(),
                  track: c.hairline,
                ),
              ],
              if (footerStart != null || footerEnd != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: Text(footerStart ?? '', style: muted)),
                    if (footerEnd != null) Text(footerEnd!, style: muted),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value, required this.track});

  final double value;
  final Color track;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(MdRadius.pill);
    return Semantics(
      value: '${(value * 100).round()}%',
      child: Container(
        height: 6,
        decoration: BoxDecoration(color: track, borderRadius: radius),
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: value,
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: MdGradients.progress,
              borderRadius: radius,
            ),
          ),
        ),
      ),
    );
  }
}
