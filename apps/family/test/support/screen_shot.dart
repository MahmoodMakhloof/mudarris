import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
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
  final elMessiri = FontLoader('packages/mudarris_design/ElMessiri')
    ..addFont(file('ElMessiri-SemiBold.ttf'))
    ..addFont(file('ElMessiri-Bold.ttf'));
  final plex = FontLoader('packages/mudarris_design/IBMPlexSansArabic');
  for (final w in ['Light', 'Regular', 'Medium', 'SemiBold', 'Bold']) {
    plex.addFont(file('IBMPlexSansArabic-$w.ttf'));
  }
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await Future.wait([elMessiri.load(), plex.load(), icons.load()]);
}

void usePhone(WidgetTester tester) {
  tester.view.physicalSize = kPhone * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

/// Writes the current frame to `$SCREENS_DIR/<name>.png`; does nothing when the variable is unset.
Future<void> saveScreen(WidgetTester tester, String name) async {
  final dir = Platform.environment['SCREENS_DIR'];
  if (dir == null || dir.isEmpty) return;
  final view = tester.binding.renderViews.first;
  // ignore: invalid_use_of_protected_member
  final layer = view.layer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & (kPhone * 2));
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').create(recursive: true).then(
      (f) => f.writeAsBytes(png!.buffer.asUint8List()),
    );
    image.dispose();
  });
}
