import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;

  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: () => setState(() => n++), child: Text('$n'));
}

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget page, {
    double buttons = 48,
    double keyboard = 0,
    ThemeData? theme,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.viewPadding = FakeViewPadding(top: 24, bottom: buttons);
    tester.view.padding = FakeViewPadding(
      top: 24,
      bottom: keyboard > 0 ? 0 : buttons,
    );
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? MdTheme.light(),
        builder: (_, child) => MdSystemBars(child: child!),
        home: page,
      ),
    );
    await tester.pumpAndSettle();
  }

  final strip = find.byKey(const Key('systemBarStrip'));

  testWidgets('a sheet ends above the buttons of the system', (tester) async {
    await pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [MdButton(label: 'تمام', onPressed: () {})],
              ),
            ),
            child: const Text('افتح'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
    expect(tester.getRect(strip), const Rect.fromLTRB(0, 752, 360, 800));
    expect(tester.getRect(find.byType(MdButton)).bottom, 752);
  });

  testWidgets('a page is told of the keyboard, less the strip', (tester) async {
    late MediaQueryData seen;
    await pump(
      tester,
      Builder(
        builder: (context) {
          seen = MediaQuery.of(context);
          return const SizedBox();
        },
      ),
      keyboard: 300,
    );
    expect(seen.viewInsets.bottom, 252);
    expect(seen.size.height, 752);
    expect(seen.padding, const EdgeInsets.only(top: 24));
    expect(seen.viewPadding.bottom, 0);
  });

  testWidgets('nothing changes where the system takes no room', (tester) async {
    await pump(tester, const Scaffold(body: _Counter()), buttons: 0);
    expect(tester.getSize(strip).height, 0);
    expect(tester.getSize(find.byType(Scaffold)).height, 800);
  });

  testWidgets('the page keeps its state when the buttons come and go', (
    tester,
  ) async {
    await pump(tester, const Scaffold(body: _Counter()));
    await tester.tap(find.text('0'));
    await tester.pump();
    tester.view.viewPadding = FakeViewPadding.zero;
    tester.view.padding = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
    expect(tester.getSize(find.byType(Scaffold)).height, 800);
  });

  testWidgets('its buttons are seen in light and in dark', (tester) async {
    for (final (theme, icons) in [
      (MdTheme.light(), Brightness.dark),
      (MdTheme.dark(), Brightness.light),
    ]) {
      await pump(tester, const Scaffold(), theme: theme);
      final style = SystemChrome.latestStyle!;
      expect(style.systemNavigationBarIconBrightness, icons);
      expect(style.systemNavigationBarContrastEnforced, isFalse);
    }
  });
}
