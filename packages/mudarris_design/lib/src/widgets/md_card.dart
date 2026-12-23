import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';
import 'md_band.dart';

/// The soft shadow of a sheet of paper. On a band it is deeper: the paper lies further above the colour.
List<BoxShadow> mdPaperShadow(MdColors c) => c.paper.isDark
    ? const []
    : c.under == null
    ? const [
        BoxShadow(
          color: Color(0x14111917),
          offset: Offset(0, 8),
          blurRadius: 22,
          spreadRadius: -10,
        ),
      ]
    : const [
        BoxShadow(
          color: Color(0x4D000000),
          offset: Offset(0, 18),
          blurRadius: 34,
          spreadRadius: -16,
        ),
      ];

/// A sheet of white paper, on the page or on a band.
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
    this.raised = false,
    this.outlined = false,
  });

  final Widget child;
  final EdgeInsetsDirectional padding;
  final Color? fill;
  final Color onFill;
  final VoidCallback? onTap;

  /// Lies over a band's edge: the deeper shadow.
  final bool raised;

  /// Lies on other paper, in a sheet or a dialog: a line around it instead of a shadow.
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final c = outer.paper;
    final radius = BorderRadius.circular(MdRadius.paper);

    Widget body = Padding(padding: padding, child: child);
    if (onTap != null) {
      body = InkWell(onTap: onTap, borderRadius: radius, child: body);
    }
    return AnimatedContainer(
      duration: mdDuration(context, const Duration(milliseconds: 450)),
      decoration: BoxDecoration(
        color: fill ?? c.surface,
        borderRadius: radius,
        border: fill != null
            ? null
            : outlined
            ? Border.all(color: c.outline, width: 1.5)
            : c.isDark
            ? Border.all(color: c.hairline)
            : null,
        boxShadow: fill != null || outlined
            ? null
            : mdPaperShadow(raised ? c.onSolid(c.text, c.surface) : outer),
      ),
      child: fill == null
          ? MdOnPaper(child: body)
          : MdOnSolid(fill: fill!, on: onFill, child: body),
    );
  }
}

/// Gives [child] the page's own colours again on a sheet of paper that lies on a band.
class MdOnPaper extends StatelessWidget {
  const MdOnPaper({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final c = outer.paper;
    final words = DefaultTextStyle.merge(
      style: MdType.body.copyWith(color: c.text),
      child: IconTheme.merge(
        data: IconThemeData(color: c.text),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
    if (outer.under == null) return words;
    return Theme(
      data: Theme.of(context).copyWith(
        extensions: <ThemeExtension<dynamic>>[c],
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(foregroundColor: c.textMuted),
        ),
      ),
      child: words,
    );
  }
}
