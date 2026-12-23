import 'package:flutter/widgets.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_avatar.dart';
import 'md_mark.dart';

/// A centred empty state: an icon of the section (or the mark), a title, optional body and
/// an optional action (usually an `MdButton`).
class MdEmptyState extends StatelessWidget {
  const MdEmptyState({
    super.key,
    required this.title,
    this.body,
    this.action,
    this.icon,
    this.section = MdSection.info,
  });

  final String title;
  final String? body;
  final Widget? action;
  final IconData? icon;
  final MdSection section;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: MdSpace.s6,
        vertical: MdSpace.s6,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon == null)
            const MdMark(size: 56, tile: true)
          else
            MdIconTile(icon!, section: section, size: 56),
          const SizedBox(height: MdSpace.s3),
          Text(
            title,
            textAlign: TextAlign.center,
            style: MdType.titleM.copyWith(color: c.text),
          ),
          if (body != null) ...[
            const SizedBox(height: MdSpace.s1),
            Text(
              body!,
              textAlign: TextAlign.center,
              style: MdType.body.copyWith(color: c.textMuted),
            ),
          ],
          if (action != null) ...[const SizedBox(height: MdSpace.s4), action!],
        ],
      ),
    );
  }
}
