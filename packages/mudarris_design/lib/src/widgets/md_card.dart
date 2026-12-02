import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// A surface card: paper (light) or raised onyx (dark), with a hairline
/// border and `MdRadius.lg` corners.
///
/// [inverse] gives the onyx hero card from `ui-direction.html` in both
/// modes. Its content is themed with the dark colour set, so text, pills and
/// gold read correctly on onyx even inside a light app.
class MdCard extends StatelessWidget {
  const MdCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsetsDirectional.all(16),
    this.inverse = false,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsDirectional padding;
  final bool inverse;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final c = inverse
        ? MdColors.fromSet(
            mdDark,
          ).copyWith(accent: outer.accent, onAccent: outer.onAccent)
        : outer;
    final radius = BorderRadius.circular(inverse ? MdRadius.xl : MdRadius.lg);
    final dark = Theme.of(context).brightness == Brightness.dark;

    final decoration = inverse
        ? BoxDecoration(
            gradient: MdGradients.onyxRadial,
            borderRadius: radius,
            // On an onyx page the hero needs a hairline to separate it.
            border: dark ? Border.all(color: c.hairline) : null,
          )
        : BoxDecoration(
            color: c.surface,
            borderRadius: radius,
            border: Border.all(color: c.hairline),
          );

    Widget body = DefaultTextStyle.merge(
      style: MdType.body.copyWith(color: c.text),
      child: IconTheme.merge(
        data: IconThemeData(color: c.text),
        child: Padding(padding: padding, child: child),
      ),
    );
    if (onTap != null) {
      body = InkWell(onTap: onTap, borderRadius: radius, child: body);
    }

    Widget card = Material(
      type: MaterialType.transparency,
      child: Ink(decoration: decoration, child: body),
    );
    if (inverse) {
      card = Theme(
        data: MdTheme.dark().copyWith(extensions: <ThemeExtension<dynamic>>[c]),
        child: card,
      );
    }
    return card;
  }
}
