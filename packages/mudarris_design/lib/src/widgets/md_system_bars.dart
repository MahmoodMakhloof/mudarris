import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../md_colors.dart';

/// Around the whole app (`MaterialApp.builder`). Since Android 15 an app is drawn under the system's own buttons at the bottom
/// of the screen; here they keep a strip to themselves, as they did on every Android before, so no sheet, button or list ends
/// under them. Where the system takes no room at the bottom, the strip has no height.
class MdSystemBars extends StatelessWidget {
  const MdSystemBars({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final strip = mq.viewPadding.bottom;
    final icons = Theme.of(context).brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    final color = MdColors.of(context).surface;
    // Always the same tree, with or without a strip: a page in a full screen must not lose its state when the buttons go.
    return Column(
      children: [
        Expanded(
          child: MediaQuery(
            data: mq.copyWith(
              size: Size(mq.size.width, mq.size.height - strip),
              padding: mq.padding.copyWith(bottom: 0),
              viewPadding: mq.viewPadding.copyWith(bottom: 0),
              // The keyboard is measured from the bottom of the screen, and the app now ends above it.
              viewInsets: mq.viewInsets.copyWith(
                bottom: math.max(0, mq.viewInsets.bottom - strip),
              ),
            ),
            child: child,
          ),
        ),
        AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            systemNavigationBarColor: color,
            systemNavigationBarDividerColor: color,
            systemNavigationBarIconBrightness: icons,
            // Otherwise the system lays a grey veil on the strip, and its dark buttons are lost in it.
            systemNavigationBarContrastEnforced: false,
          ),
          child: ColoredBox(
            key: const Key('systemBarStrip'),
            color: color,
            child: SizedBox(height: strip, width: double.infinity),
          ),
        ),
      ],
    );
  }
}
