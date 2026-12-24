import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_list_group.dart';
import 'md_read_text.dart';

/// A row; a sheet of paper on its own, plain inside an [MdListGroup]: optional [leading], a title with an optional subtitle on
/// the start side, and [trailing] (usually an `MdPill`) on the end side.
class MdListRow extends StatelessWidget {
  const MdListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.leading,
    this.onTap,
    this.written = false,
    this.subtitleLines = 2,
    this.by,
  });

  final String title;

  /// The title is something a person wrote in whatever language, a question: it reads in its own direction.
  final bool written;
  final String? subtitle;

  /// A subtitle that does not fit goes on to a second line: beside a pill or two buttons one line of a small phone is
  /// only a few words long.
  final int subtitleLines;

  /// Who did it and when, under the subtitle in the ink of the title.
  final String? by;
  final Widget? trailing;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (!MdListGroup.contains(context)) {
      return MdListGroup(children: [_row(context)]);
    }
    return _row(context);
  }

  Widget _row(BuildContext context) {
    final c = MdColors.of(context).paper;
    const radius = BorderRadius.zero;
    return Material(
      type: MaterialType.transparency,
      child: Ink(
        color: c.surface,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            child: IconTheme.merge(
              data: IconThemeData(color: c.text),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 14)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          textDirection: written
                              ? readingDirection(title)
                              : null,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MdType.titleM.copyWith(
                            color: c.text,
                            height: 1.25,
                          ),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            maxLines: subtitleLines,
                            overflow: TextOverflow.ellipsis,
                            style: MdType.bodyS.copyWith(color: c.textMuted),
                          ),
                        if (by != null)
                          Text(
                            by!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MdType.bodyS.copyWith(
                              color: c.text,
                              fontWeight: FontWeight.w700,
                            ),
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
