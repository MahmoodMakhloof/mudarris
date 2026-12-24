import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/url_opener.dart';
import 'package:mudarris_family/features/settings/settings_page.dart';

class _Opener implements UrlOpener {
  final opened = <Uri>[];

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return true;
  }
}

void main() {
  tearDown(getIt.reset);

  testWidgets('a parent finds who to write to, and what is kept', (
    tester,
  ) async {
    final opener = _Opener();
    getIt.registerSingleton<UrlOpener>(opener);
    await tester.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: SettingsPage(),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('settings-contact')));
    await tester.tap(find.byKey(const Key('settings-privacy')));
    expect(opener.opened, [
      Uri.parse('https://mudarris.online/contact'),
      Uri.parse('https://mudarris.online/privacy'),
    ]);
  });
}
