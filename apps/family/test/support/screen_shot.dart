import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A small, common phone: 360 x 740 logical pixels.
const Size kPhone = Size(360, 740);

const _fonts = '../../packages/mudarris_design/fonts';

/// The brand fonts and the icons, so text has its real widths (the test font is a square per letter).
Future<void> loadBrandFonts() async {
  Future<ByteData> file(String name) async =>
      ByteData.sublistView(await File('$_fonts/$name').readAsBytes());
  final brand = FontLoader('packages/mudarris_design/Zain');
  for (final w in ['Regular', 'Bold', 'ExtraBold']) {
    brand.addFont(file('Zain-$w.ttf'));
  }
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await Future.wait([brand.load(), icons.load()]);
}

/// A phone of [kPhone]. `SCREENS_DARK=1` puts it in the dark theme and `SCREENS_TEXT=1.3` in larger text, to look at
/// every screen that way too.
void usePhone(WidgetTester tester) {
  tester.view.physicalSize = kPhone * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final env = Platform.environment;
  final phone = tester.platformDispatcher;
  addTearDown(phone.clearAllTestValues);
  if (env['SCREENS_DARK'] == '1') {
    phone.platformBrightnessTestValue = ui.Brightness.dark;
  }
  if (double.tryParse(env['SCREENS_TEXT'] ?? '') case final scale?) {
    phone.textScaleFactorTestValue = scale;
  }
}

/// Writes the current frame to `$SCREENS_DIR/<name>.png`; does nothing when the variable is unset.
Future<void> saveScreen(WidgetTester tester, String name) async {
  final dir = Platform.environment['SCREENS_DIR'];
  if (dir == null || dir.isEmpty) return;
  final view = tester.binding.renderViews.first;
  // Real shadows, not the solid outlines tests draw instead.
  final off = debugDisableShadows;
  debugDisableShadows = false;
  void repaint(RenderObject o) {
    o.markNeedsPaint();
    o.visitChildren(repaint);
  }

  repaint(view);
  await tester.pump();
  // ignore: invalid_use_of_protected_member
  final layer = view.layer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & (kPhone * 2));
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png')
        .create(recursive: true)
        .then((f) => f.writeAsBytes(png!.buffer.asUint8List()));
    image.dispose();
  });
  debugDisableShadows = off;
  repaint(view);
}
