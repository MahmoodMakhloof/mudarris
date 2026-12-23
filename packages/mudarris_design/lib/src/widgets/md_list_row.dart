import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_list_group.dart';

/// A row; bordered on its own, plain inside an [MdListGroup]: optional [leading], a title with an optional subtitle on
/// the start side, and [trailing] (usually an `MdPill`) on the end side.
class MdListRow extends StatelessWidget {
  const MdListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.leading,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final grouped = MdListGroup.contains(context);
    final radius = grouped
        ? BorderRadius.zero
        : BorderRadius.circular(MdRadius.lg);
    return Material(
      type: MaterialType.transparency,
      child: Ink(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: radius,
          border: grouped ? null : Border.all(color: c.hairline),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 14,
              vertical: 11,
            ),
            child: IconTheme.merge(
              data: IconThemeData(color: c.text),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 12)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MdType.bodyStrong.copyWith(color: c.text),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MdType.caption.copyWith(color: c.textMuted),
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 12),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
