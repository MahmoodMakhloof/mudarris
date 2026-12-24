import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/home/parent_home_view.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import 'home_fixtures.dart';

Future<void> pump(WidgetTester t, ParentHome h) => t.pumpWidget(
  MaterialApp(
    theme: MdTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: ParentHomeView(h)),
    ),
  ),
);

Iterable<String> allText(WidgetTester t) => t
    .widgetList<Text>(find.byType(Text))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '');

void main() {
  testWidgets('teacher, group and schedule with Arabic day names', (t) async {
    await pump(t, parentHome());
    expect(find.text('أ. سامي'), findsWidgets);
    expect(find.text('نتعلم بشغف'), findsOneWidget);
    expect(find.text('أولى ثانوي - سبت'), findsOneWidget);
    expect(find.textContaining('السبت'), findsWidgets);
    expect(find.textContaining('الثلاثاء'), findsWidgets);
    expect(find.text('السبت 4:00 م'), findsOneWidget);
  });

  testWidgets('date header comes from the server today, never the clock', (
    t,
  ) async {
    await pump(t, parentHome(today: '2026-12-10'));
    expect(find.textContaining('ديسمبر 2026'), findsWidgets);
    expect(find.textContaining('الخميس'), findsWidgets);
    expect(allText(t).where((s) => s.contains('2030')), isEmpty);
    // The device clock is 2030+ here: the view must not have read it.
    expect(DateTime.now().year, greaterThanOrEqualTo(2026));
  });

  test('home views never read the device clock', () {
    for (final f in Directory('lib/features/home').listSync()) {
      if (f is File && f.path.endsWith('.dart')) {
        expect(f.readAsStringSync(), isNot(contains('DateTime.now')));
      }
    }
    expect(
      File('lib/core/dates.dart').readAsStringSync(),
      isNot(contains('DateTime.now')),
    );
  });

  testWidgets('month counts and the last days', (t) async {
    await pump(t, parentHome());
    expect(find.text(homeAttendance), findsOneWidget);
    expect(find.text(homeHomework), findsOneWidget);
    // 5 present and 2 late out of 8; 5 homeworks in out of 8.
    expect(find.text('7 من 8'), findsOneWidget);
    expect(find.text('1 غائب، 2 متأخر'), findsOneWidget);
    expect(find.text('5 من 8'), findsOneWidget);
    expect(find.text('2 ماتسلّمش، 1 ماتعملش، 1 متأخر'), findsOneWidget);
    expect(
      find.byKey(const Key('last-day-attendance-2026-12-08')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('last-day-homework-2026-12-09')),
      findsOneWidget,
    );
  });

  testWidgets('latest exam shows title, marks and percent', (t) async {
    await pump(t, parentHome());
    expect(find.text('اختبار الجبر'), findsOneWidget);
    expect(find.text('17'), findsOneWidget);
    expect(find.text('من 20'), findsOneWidget);
    expect(find.textContaining('85%'), findsOneWidget);
  });

  testWidgets(
    'money card: status pill, remaining, pay-by, totals, last payment',
    (t) async {
      await pump(t, parentHome());
      expect(find.text(invoicePartial), findsOneWidget);
      final amounts = t.widgetList<AmountText>(find.byType(AmountText));
      expect(
        amounts.map((a) => a.m.toWire()),
        containsAll(['777.77', '888.88', '50.00', '100.00']),
      );
      expect(find.textContaining('5 يناير 2027'), findsOneWidget);
      expect(find.text(moneyOutstanding), findsOneWidget);
      expect(find.text(moneyCredit), findsOneWidget);
      expect(find.text('هيتخصم لوحده من الشهر الجاي'), findsOneWidget);
      expect(find.text(moneyLastPayment), findsOneWidget);
    },
  );

  testWidgets('who pays by the class reads how many are left', (t) async {
    final json = parentHomeJson(credit: '250.00');
    (json['money']! as Map)['classesLeft'] = 5;
    await pump(t, ParentHome.fromJson(json));
    expect(find.text('يكفّي 5 حصص'), findsOneWidget);
  });

  testWidgets('a paid month has no last day to pay', (t) async {
    final json = parentHomeJson(invoiceStatus: 'paid');
    ((json['money']! as Map)['currentInvoice']! as Map)
      ..['paid'] = '300.00'
      ..['remaining'] = '0.00';
    await pump(t, ParentHome.fromJson(json));
    expect(find.text(invoicePaid), findsOneWidget);
    expect(find.textContaining(moneyPayBy), findsNothing);
  });

  testWidgets('no current invoice shows the empty line', (t) async {
    await pump(t, parentHome(noInvoice: true));
    expect(find.text('الشهر ده من غير فاتورة'), findsOneWidget);
    expect(find.text(invoicePartial), findsNothing);
  });

  testWidgets('overdue is shown as the server derived it', (t) async {
    await pump(
      t,
      ParentHome.fromJson(parentHomeJson(invoiceStatus: 'overdue')),
    );
    final pill = t.widget<MdPill>(find.byKey(const Key('invoice-pill')));
    expect(pill.label, invoiceOverdue);
    expect(pill.tone, MdPillTone.warn);
  });

  testWidgets('an unknown invoice status renders as Arabic fallback copy', (
    t,
  ) async {
    await pump(
      t,
      ParentHome.fromJson(parentHomeJson(invoiceStatus: 'brand_new')),
    );
    expect(find.text('brand_new'), findsNothing);
    expect(find.text(genericUnknown), findsOneWidget);
  });

  testWidgets('Western digits only', (t) async {
    await pump(t, parentHome());
    final arabicIndic = RegExp('[٠-٩۰-۹]');
    expect(allText(t).where(arabicIndic.hasMatch), isEmpty);
  });
}
