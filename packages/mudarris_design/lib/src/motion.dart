import 'package:flutter/material.dart';

import 'tokens.g.dart';

/// True when the phone asks for less motion: jump to the end state instead.
bool mdReduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// [duration], or zero when the phone asks for less motion.
Duration mdDuration(BuildContext context, Duration duration) =>
    mdReduceMotion(context) ? Duration.zero : duration;

/// The push between pages: the new page slides in from the end edge over the
/// old one, which moves a quarter of the way and dims.
class MdPageTransitions extends PageTransitionsBuilder {
  const MdPageTransitions();

  static const _curve = Cubic(0.32, 0.72, 0, 1);

  @override
  Duration get transitionDuration => const Duration(milliseconds: 360);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (mdReduceMotion(context)) return child;
    if (route.fullscreenDialog) {
      return SlideTransition(
        position: animation.drive(
          Tween(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).chain(CurveTween(curve: _curve)),
        ),
        child: child,
      );
    }
    final direction = Directionality.of(context);
    return SlideTransition(
      textDirection: direction,
      position: secondaryAnimation.drive(
        Tween(
          begin: Offset.zero,
          end: const Offset(-0.25, 0),
        ).chain(CurveTween(curve: _curve)),
      ),
      child: SlideTransition(
        textDirection: direction,
        position: animation.drive(
          Tween(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).chain(CurveTween(curve: _curve)),
        ),
        child: child,
      ),
    );
  }
}

/// Fades and settles [child] when it changes, e.g. between states of a page.
class MdSwitcher extends StatelessWidget {
  const MdSwitcher({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: mdDuration(context, MdMotion.base),
    switchInCurve: MdMotion.easing,
    switchOutCurve: Curves.easeOut,
    child: child,
  );
}
