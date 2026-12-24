import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_band.dart';

/// The band at the top of a page that belongs to one group or teacher, inside the page's body: solid in its colour, with
/// the way back, the title at headline size and actions. [below] goes on in the same colour, and [overlap] is a card that
/// hangs off the lower edge. A page with nothing under its title uses `MdAppBar`.
class MdHeader extends StatelessWidget {
  const MdHeader({
    super.key,
    required this.title,
    this.subtitle,
    required this.color,
    this.on = const Color(0xFFFFFFFF),
    this.actions = const [],
    this.below,
    this.overlap,
  });

  final String title;
  final String? subtitle;
  final Color color;
  final Color on;
  final List<Widget> actions;
  final Widget? below;
  final Widget? overlap;

  /// The clock and the battery on [color].
  static SystemUiOverlayStyle statusBarOn(Color color) =>
      (color.computeLuminance() > 0.4
              ? SystemUiOverlayStyle.dark
              : SystemUiOverlayStyle.light)
          .copyWith(statusBarColor: Colors.transparent);

  @override
  Widget build(BuildContext context) {
    final canPop = ModalRoute.canPopOf(context) ?? false;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: statusBarOn(color),
      child: MdBand(
        color: color,
        on: on,
        overlap: overlap,
        child: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (canPop) ...[
                      MdHeaderButton(
                        icon: Icons.arrow_back_ios_new_rounded,
                        tooltip: 'رجوع',
                        onTap: () => Navigator.maybePop(context),
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MdType.titleL.copyWith(
                              color: on,
                              height: 1.3,
                            ),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MdType.bodyS.copyWith(color: on),
                            ),
                        ],
                      ),
                    ),
                    for (final a in actions) ...[const SizedBox(width: 8), a],
                  ],
                ),
                if (below != null) ...[const SizedBox(height: 14), below!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A 44 px button on a coloured band.
class MdHeaderButton extends StatelessWidget {
  const MdHeaderButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  static const size = 44.0;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: c.surfaceSunken,
          borderRadius: BorderRadius.circular(MdRadius.lg),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox.square(
              dimension: size,
              child: Icon(icon, size: 21, color: c.text),
            ),
          ),
        ),
      ),
    );
  }
}
