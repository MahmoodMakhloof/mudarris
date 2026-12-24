import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_button.dart';

/// Shows an [MdDialog] over the brand scrim. Each action is an [MdButton];
/// wire its `onPressed` to `Navigator.pop` to close with a result.
Future<T?> showMdDialog<T>(
  BuildContext context, {
  required String title,
  String? body,
  required List<MdButton> actions,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: MdColors.of(context).scrim,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(MdSpace.s6),
      child: MdDialog(title: title, body: body, actions: actions),
    ),
  );
}

/// The dialog panel used by [showMdDialog]: title, optional body and content, and
/// a row of actions aligned to the end edge.
class MdDialog extends StatelessWidget {
  const MdDialog({
    super.key,
    required this.title,
    this.body,
    this.content,
    required this.actions,
  });

  final String title;
  final String? body;

  /// Something to fill in or to choose, under [body].
  final Widget? content;
  final List<MdButton> actions;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: title,
      child: Material(
        color: c.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MdRadius.paper),
          side: c.isDark ? BorderSide(color: c.hairline) : BorderSide.none,
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: MdType.headline.copyWith(color: c.text)),
              if (body != null) ...[
                const SizedBox(height: MdSpace.s2),
                Text(body!, style: MdType.body.copyWith(color: c.textMuted)),
              ],
              if (content != null) ...[
                const SizedBox(height: MdSpace.s4),
                content!,
              ],
              const SizedBox(height: MdSpace.s6),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
