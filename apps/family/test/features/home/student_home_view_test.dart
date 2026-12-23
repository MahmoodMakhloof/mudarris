import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/home/student_home_view.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import 'home_fixtures.dart';

Future<void> pump(WidgetTester t, StudentHome h) => t.pumpWidget(
  MaterialApp(
    theme: MdTheme.light(),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: StudentHomeView(h)),
    ),
  ),
);

Iterable<String> allText(WidgetTester t) => t
    .widgetList<Text>(find.byType(Text))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '');

void main() {
  testWidgets('no money anywhere: no AmountText, no ج.م, no amount values', (
    t,
  ) async {
    // The body even carries distinctive money values; none may be rendered.
    final body = studentHomeJson()
      ..['money'] = {'remaining': '777.77', 'outstandingTotal': '888.88'};
    await pump(t, StudentHome.fromJson(body));
    expect(find.byType(AmountText), findsNothing);
    final text = allText(t).join('|');
    expect(text, isNot(contains('ج.م')));
    expect(text, isNot(contains('777.77')));
    expect(text, isNot(contains('888.88')));
    // Exam marks are not money (P4-4) and still render.
    expect(find.textContaining('17/20'), findsOneWidget);
  });

  testWidgets('the same learning content as the parent view', (t) async {
    await pump(t, studentHome());
    expect(find.text('أ. سامي'), findsWidgets);
    expect(find.text('أولى ثانوي - سبت'), findsOneWidget);
    expect(find.textContaining('السبت'), findsWidgets);
    expect(find.textContaining('ديسمبر 2026'), findsWidgets);
    expect(find.text('اختبار الجبر'), findsOneWidget);
    expect(find.byKey(const Key('attendance-late')), findsOneWidget);
    expect(find.text(moneyOutstanding), findsNothing);
    expect(find.text(moneyCredit), findsNothing);
  });

  for (final (state, label, tone) in [
    ('overdue', 'متأخر', MdPillTone.warn),
    ('due', 'مطلوب سداد', MdPillTone.caution),
    ('paid', 'مسدد', MdPillTone.ok),
  ]) {
    testWidgets('subscription $state shows «$label»', (t) async {
      await pump(t, studentHome(state: state));
      final pill = t.widget<MdPill>(find.byKey(const Key('subscription-pill')));
      expect(pill.label, label);
      expect(pill.tone, tone);
    });
  }

  testWidgets('subscription none hides the pill', (t) async {
    await pump(t, studentHome(state: 'none'));
    expect(find.byKey(const Key('subscription-pill')), findsNothing);
    expect(find.text('مطلوب سداد'), findsNothing);
    expect(find.text('مسدد'), findsNothing);
  });

  test('a parent body is not a student home', () {
    expect(
      () => StudentHome.fromJson(parentHomeJson()),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => ParentHome.fromJson(studentHomeJson()),
      throwsA(isA<FormatException>()),
    );
  });
}
