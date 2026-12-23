import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// The top of a page that belongs to one group: solid in its colour, with the
/// way back, a title and actions. [below] sits under them in the same colour,
/// and [overlap] is a card that hangs off the bottom edge.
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

  static const _hang = 26.0;

  @override
  Widget build(BuildContext context) {
    final canPop = ModalRoute.canPopOf(context) ?? false;
    final outer = Theme.of(context);
    final c = MdColors.of(context);
    final time = mdDuration(context, const Duration(milliseconds: 450));
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            bottom: overlap == null ? 0 : _hang,
            child: AnimatedContainer(duration: time, color: color),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SafeArea(
                bottom: false,
                child: Theme(
                  data: outer.copyWith(
                    extensions: <ThemeExtension<dynamic>>[c.onSolid(color, on)],
                    iconTheme: IconThemeData(color: on),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        10,
                        16,
                        14,
                      ),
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
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: MdType.titleM.copyWith(color: on),
                                    ),
                                    if (subtitle != null)
                                      Text(
                                        subtitle!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MdType.caption.copyWith(
                                          color: on,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              for (final a in actions) ...[
                                const SizedBox(width: 8),
                                a,
                              ],
                            ],
                          ),
                          if (below != null) ...[
                            const SizedBox(height: 12),
                            below!,
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (overlap != null)
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                  ),
                  child: overlap,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A 44 px button on a coloured header.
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

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Semantics(
      button: true,
      label: tooltip,
      child: Material(
        color: const Color(0x2E000000),
        borderRadius: BorderRadius.circular(MdRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: 44,
            child: Icon(icon, size: 21, color: MdColors.of(context).text),
          ),
        ),
      ),
    ),
  );
}
