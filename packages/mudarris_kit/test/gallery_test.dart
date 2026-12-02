import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

final _now = DateTime.utc(2026, 12, 2, 10, 30);

/// Every kit widget, as an app screen would use it.
List<Widget> _gallery(
  NormalizingController money,
  NormalizingController phone,
) => [
  AmountText(Money.parse('48250')),
  AmountText(Money.parse('1250000.75'), size: AmountSize.title),
  AmountText(Money.parse('48250.50'), size: AmountSize.hero),
  AmountText(Money.parse('999999999.99'), size: AmountSize.hero),
  AmountText(Money.parse('-125.50')),
  AmountText(Money.parse('48250'), hidden: true),
  AmountText(Money.parse('48250'), size: AmountSize.hero, hidden: true),
  MdTextField(
    label: 'المبلغ المدفوع',
    controller: money,
    keyboardType: money.keyboardType,
    textDirection: TextDirection.ltr,
  ),
  MdTextField(
    label: 'رقم ولي الأمر',
    controller: phone,
    keyboardType: phone.keyboardType,
    textDirection: TextDirection.ltr,
  ),
  Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final s in ['paid', 'partial', 'pending', 'overdue', 'cancelled'])
        MdPill(label: s, tone: invoiceTone(s)),
      for (final s in ['present', 'late', 'absent'])
        MdPill(label: s, tone: attendanceTone(s)),
    ],
  ),
  StaleBanner(_now.subtract(const Duration(minutes: 1234)), clock: () => _now),
  StaleBanner(
    _now.subtract(const Duration(minutes: 5)),
    error:
        'تعذّر الاتصال بالخادم. سيتم إعادة المحاولة تلقائياً عند عودة الإنترنت.',
    clock: () => _now,
  ),
  const StaleBanner(null, error: 'لا يوجد اتصال'),
  const KitSkeleton.line(),
  const KitSkeleton.line(width: 160),
  const KitSkeleton.box(height: 72),
];

Future<void> _pumpGallery(WidgetTester tester, ThemeData theme) async {
  final money = NormalizingController.money(
    text: '\u0662\u0665\u0660\u066B\u0665',
  );
  final phone = NormalizingController.phone(
    text: '\u0660\u0661\u0660 \u0661\u0662\u0663',
  );
  addTearDown(money.dispose);
  addTearDown(phone.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsetsDirectional.all(16),
          children: [
            for (final w in _gallery(money, phone))
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: 12),
                child: w,
              ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  for (final (name, theme) in [
    ('light', MdTheme.light()),
    ('dark', MdTheme.dark()),
    ('light sapphire', MdTheme.light(accent: accentFromBranding('#2B4C8D'))),
  ]) {
    for (final width in [320.0, 412.0]) {
      testWidgets('gallery $name @ $width: RTL ar, no overflow, no exception', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await _pumpGallery(tester, theme);

        expect(tester.takeException(), isNull);
        final ctx = tester.element(find.byType(ListView));
        expect(Directionality.of(ctx), TextDirection.rtl);
        expect(Localizations.localeOf(ctx), const Locale('ar'));
        expect(find.byType(AmountText), findsNWidgets(7));
        expect(find.byType(StaleBanner), findsNWidgets(3));
        expect(find.byType(KitSkeleton), findsNWidgets(3));
      });
    }
  }

  testWidgets('control: the harness does catch an overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.rtl,
        child: Row(children: [SizedBox(width: 400, height: 10)]),
      ),
    );
    expect(tester.takeException(), isA<FlutterError>());
  });
}
