import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// Visual weight of an [MdButton].
enum MdButtonKind { primary, secondary, ghost, danger }

/// The Mudarris button: 54 px tall, or 44 with [dense] for one that sits in a row or a card.
///
/// - primary: green fill, white text (the one main action on a screen); on a band, paper with the band's colour on it;
/// - secondary: the primary's tint, for the second action;
/// - ghost: an outline;
/// - danger: warn text on warnSoft.
///
/// A null [onPressed] disables the button at 40% opacity. [loading] swaps the
/// label for an 18 px spinner, keeps the button's width and ignores taps.
class MdButton extends StatelessWidget {
  const MdButton({
    super.key,
    required this.label,
    this.onPressed,
    this.kind = MdButtonKind.primary,
    this.icon,
    this.loading = false,
    this.expand = false,
    this.dense = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final MdButtonKind kind;
  final IconData? icon;
  final bool loading;
  final bool expand;
  final bool dense;

  double get _iconSize => dense ? 18 : 20;
  static const _iconGap = 9.0;
  static const _spinner = 18.0;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (Color fill, Color ink, Color? border) = switch (kind) {
      MdButtonKind.primary => (c.primary, c.onPrimary, null),
      MdButtonKind.secondary => (c.primarySoft, c.primaryText, null),
      MdButtonKind.ghost => (
        c.under == null ? c.surface : Colors.transparent,
        c.text,
        c.outline,
      ),
      MdButtonKind.danger => (c.warnSoft, c.warn, null),
    };
    final enabled = onPressed != null;
    final style = (dense ? MdType.bodyStrong : MdType.titleM).copyWith(
      color: ink,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(dense ? MdRadius.md : MdRadius.lg),
      side: border == null
          ? BorderSide.none
          : BorderSide(color: border, width: 1.5),
    );

    final Widget content;
    if (loading) {
      content = SizedBox(
        width: _contentWidth(context, style),
        height: _spinner,
        child: Center(
          child: SizedBox.square(
            dimension: _spinner,
            child: CircularProgressIndicator(strokeWidth: 2, color: ink),
          ),
        ),
      );
    } else {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: _iconSize, color: ink),
            const SizedBox(width: _iconGap),
          ],
          // A long label shrinks a little instead of being cut.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, maxLines: 1, style: style),
            ),
          ),
        ],
      );
    }

    Widget button = Material(
      color: fill,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: loading ? null : onPressed,
        customBorder: shape,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: dense ? 44 : 54, minWidth: 64),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: dense ? 16 : 20,
            ),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [Flexible(child: content)],
            ),
          ),
        ),
      ),
    );

    if (expand) button = SizedBox(width: double.infinity, child: button);
    return Semantics(
      // Its own place on the screen for a screen reader, also inside a band or a card that can be pressed.
      container: true,
      button: true,
      enabled: enabled && !loading,
      label: loading ? label : null,
      // Loading is busy, not disabled: keep full strength.
      child: Opacity(opacity: enabled || loading ? 1 : 0.4, child: button),
    );
  }

  /// Width the label row would take, so [loading] keeps the button size.
  double _contentWidth(BuildContext context, TextStyle style) {
    final painter = TextPainter(
      // Resolve like [Text] does, so inherited spacing is measured too.
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width + (icon != null ? _iconSize + _iconGap : 0);
    painter.dispose();
    return width < _spinner ? _spinner : width;
  }
}
