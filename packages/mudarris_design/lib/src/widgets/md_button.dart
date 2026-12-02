import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// Visual weight of an [MdButton].
enum MdButtonKind { primary, secondary, ghost, danger }

/// The Mudarris button: 48 px tall, `MdRadius.md` corners.
///
/// - primary: gold fill, onGold text (the one main action on a screen);
/// - secondary: onyx fill in light, ivory fill in dark;
/// - ghost: transparent with a hairline border;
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
  });

  final String label;
  final VoidCallback? onPressed;
  final MdButtonKind kind;
  final IconData? icon;
  final bool loading;
  final bool expand;

  static const _height = 48.0;
  static const _iconSize = 18.0;
  static const _iconGap = 8.0;
  static const _spinner = 18.0;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (Color fill, Color ink, Color? border) = switch (kind) {
      MdButtonKind.primary => (c.gold, c.onGold, null),
      MdButtonKind.secondary => (c.surfaceInverse, c.onSurfaceInverse, null),
      MdButtonKind.ghost => (Colors.transparent, c.text, c.hairline),
      MdButtonKind.danger => (c.warnSoft, c.warn, null),
    };
    final enabled = onPressed != null;
    final style = MdType.bodyStrong.copyWith(color: ink);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(MdRadius.md),
      side: border == null ? BorderSide.none : BorderSide(color: border),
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
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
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
          constraints: const BoxConstraints(minHeight: _height, minWidth: 64),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 20),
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
