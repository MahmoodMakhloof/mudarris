import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_band.dart';
import 'md_header.dart';

/// The band at the top of a page, for `Scaffold.appBar`: solid in the colour of the part of the app it belongs to (or of
/// one group or teacher, with [color]), the way back, and the title at headline size.
///
/// [large] is a tab's own page: a larger title and no way back.
class MdAppBar extends StatelessWidget implements PreferredSizeWidget {
  const MdAppBar({
    super.key,
    required this.title,
    this.titleWidget,
    this.section = MdSection.info,
    this.color,
    this.on = const Color(0xFFFFFFFF),
    this.actions = const [],
    this.bottom,
    this.large = false,
  });

  /// The page's name; [titleWidget] is drawn instead when given.
  final String title;
  final Widget? titleWidget;
  final MdSection section;
  final Color? color;
  final Color on;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;
  final bool large;

  double get _bar => large ? 80 : 68;

  @override
  Size get preferredSize =>
      Size.fromHeight(_bar + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final (fill, ink) = color == null
        ? MdColors.of(context).paper.solid(section)
        : (color!, on);
    final route = ModalRoute.of(context);
    final back = !large && (route?.impliesAppBarDismissal ?? false);
    final closes = route is PageRoute && route.fullscreenDialog;
    final words = MaterialLocalizations.of(context);
    return MdOnSolid(
      fill: fill,
      on: ink,
      child: AppBar(
        toolbarHeight: _bar,
        backgroundColor: fill,
        foregroundColor: ink,
        automaticallyImplyLeading: false,
        leadingWidth: 16 + MdHeaderButton.size,
        leading: back
            ? Align(
                alignment: AlignmentDirectional.centerEnd,
                child: MdHeaderButton(
                  icon: closes
                      ? Icons.close_rounded
                      : Icons.arrow_back_ios_new_rounded,
                  tooltip: closes
                      ? words.closeButtonTooltip
                      : words.backButtonTooltip,
                  onTap: () => Navigator.maybePop(context),
                ),
              )
            : null,
        titleSpacing: back ? 14 : 16,
        title:
            titleWidget ??
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                title,
                maxLines: 1,
                style: (large ? MdType.displayL : MdType.headline).copyWith(
                  color: ink,
                ),
              ),
            ),
        actions: actions.isEmpty
            ? null
            : [...actions, const SizedBox(width: 6)],
        bottom: bottom,
      ),
    );
  }
}
