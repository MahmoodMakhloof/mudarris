import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// A surface card: white (light) or raised (dark), with a hairline border.
///
/// [fill] makes it a solid card in a group's or teacher's colour, with
/// [onFill] on top. The colours inside it follow, so text, pills and icons
/// read correctly. It cross-fades when the colour changes.
class MdCard extends StatelessWidget {
  const MdCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsetsDirectional.all(16),
    this.fill,
    this.onFill = const Color(0xFFFFFFFF),
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsDirectional padding;
  final Color? fill;
  final Color onFill;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final c = fill == null ? outer : outer.onSolid(fill!, onFill);
    final radius = BorderRadius.circular(
      fill == null ? MdRadius.lg : MdRadius.xl,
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
    final card = AnimatedContainer(
      duration: mdDuration(context, const Duration(milliseconds: 450)),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: radius,
        border: fill == null ? Border.all(color: c.hairline) : null,
      ),
      child: Material(type: MaterialType.transparency, child: body),
    );
    if (fill == null) return card;
    return Theme(
      data: Theme.of(
        context,
      ).copyWith(extensions: <ThemeExtension<dynamic>>[c]),
      child: card,
    );
  }
}
