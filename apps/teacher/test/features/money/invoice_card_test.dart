import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/features/money/invoice_card.dart';

import '../../support/fake_money.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    InvoiceView view, {
    String name = 'منى سعيد',
    double text = 1,
  }) async {
    tester.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        builder: (_, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: text,
          maxScaleFactor: text,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              InvoiceCard(view: view, studentName: name, onCollect: () {}),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('large text moves the status under the month, not off the card', (
    tester,
  ) async {
    final late = invoiceView(
      's1',
      '2026-12',
      collected: '100.00',
      status: 'partial',
      overdue: true,
    );
    await pump(tester, late, text: 1.3);
    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(InvoiceCard));
    final pills = find.byType(MdPill);
    expect(pills, findsNWidgets(2));
    for (var i = 0; i < 2; i++) {
      final pill = tester.getRect(pills.at(i));
      expect(pill.left, greaterThanOrEqualTo(card.left));
      expect(pill.right, lessThanOrEqualTo(card.right));
    }
  });

  testWidgets('a long name is whole beside the money', (tester) async {
    const name = 'عمر طارق عبد العزيز السيد';
    await pump(tester, invoiceView('s1', '2026-12'), name: name);
    final text = tester.renderObject<RenderParagraph>(find.text(name));
    expect(text.didExceedMaxLines, isFalse);
  });
}
