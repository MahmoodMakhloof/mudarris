import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_bars.dart';
import 'md_card.dart';
import 'md_pill.dart';
import 'md_rolling_text.dart';

/// One key number: caption, a rolling value, an optional badge, a bar and a
/// start/end footer. [segments] splits the bar by state; [progress] fills it.
class MdStatCard extends StatelessWidget {
  const MdStatCard({
    super.key,
    required this.caption,
    required this.value,
    this.badge,
    this.badgeTone = MdPillTone.soft,
    this.progress,
    this.segments,
    this.segmentsLabel,
    this.icon,
    this.section,
    this.footerStart,
    this.footerEnd,
  });

  final String caption;
  final String value;
  final String? badge;
  final MdPillTone badgeTone;

  /// 0..1. The bar fills from the start edge.
  final double? progress;
  final List<MdSegment>? segments;
  final String? segmentsLabel;
  final IconData? icon;
  final MdSection? section;
  final String? footerStart;
  final String? footerEnd;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final muted = MdType.caption.copyWith(color: c.textMuted);
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 18,
                  color: section == null ? c.textMuted : c.section(section!).$1,
                ),
                const SizedBox(width: 7),
              ],
              Expanded(
                child: Text(
                  caption,
                  style: MdType.bodyS.copyWith(
                    color: c.textMuted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              if (badge != null) ...[
                const SizedBox(width: 8),
                MdPill(label: badge!, tone: badgeTone),
              ],
            ],
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: MdRollingText(
              value,
              smallUnit: true,
              style: MdType.displayXl.copyWith(color: c.text),
            ),
          ),
          if (segments != null) ...[
            const SizedBox(height: 10),
            MdStackedBar(segments: segments!, semanticsLabel: segmentsLabel),
          ] else if (progress != null) ...[
            const SizedBox(height: 10),
            MdProgressBar(
              value: progress!,
              color: section == null ? null : c.section(section!).$1,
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
      ),
    );
  }
}
