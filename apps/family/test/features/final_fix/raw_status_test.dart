import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/exams/exam_row.dart';
import 'package:mudarris_family/features/home/home_sections.dart';
import 'package:mudarris_family/features/home/parent_home_view.dart';
import 'package:mudarris_family/features/money/invoice_tile.dart';
import 'package:mudarris_family/features/money/payment_tile.dart';

import '../home/home_fixtures.dart';

Widget _host(Widget child) => MaterialApp(
  theme: MdTheme.light(),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

ExamSummary _exam({
  String status = 'graded',
  String? score = '17.00',
  String? total = '20.00',
  num? percent = 85,
}) => ExamSummary.fromJson({
  'examId': '11111111-1111-4111-8111-111111111111',
  'title': 'اختبار الجبر',
  'subject': 'math',
  'examDate': '2026-12-01',
  'status': status,
  'score': score,
  'totalMarks': total,
  'percent': percent,
  'submittedAt': '2026-12-01T10:30:00.000Z',
});

bool _hasPill(WidgetTester t, String label, MdPillTone tone) => t
    .widgetList<MdPill>(find.byType(MdPill))
    .any((p) => p.label == label && p.tone == tone);

void main() {
  group('B-I2: no raw server strings', () {
    test('examStatusText maps every status to Arabic', () {
      expect(
        examStatusText(_exam(status: 'essay_pending', score: null)),
        examPending,
      );
      expect(examStatusText(_exam(status: 'absent', score: null)), examAbsent);
      expect(examStatusText(_exam(status: 'graded', score: null)), examGraded);
      expect(
        examStatusText(_exam(status: 'martian_status', score: null)),
        genericUnknown,
      );
      expect(examStatusText(_exam(status: '', score: null)), genericUnknown);
    });

    test('attendance and homework labels never return the raw text', () {
      expect(attendanceLabel(FamilyAttendanceStatus.unknown), genericUnknown);
      expect(homeworkLabel(FamilyHomeworkStatus.unknown), genericUnknown);
    });

    testWidgets('home latest exam without a score shows Arabic text', (
      t,
    ) async {
      await t.pumpWidget(
        _host(
          LatestExamCard(
            _exam(status: 'essay_pending', score: null, percent: null),
          ),
        ),
      );
      expect(find.text(examPending), findsOneWidget);
      expect(find.text('essay_pending'), findsNothing);
    });

    testWidgets('home money card: an unknown invoice status is Arabic', (
      t,
    ) async {
      final json = parentHomeJson(invoiceStatus: 'martian');
      await t.pumpWidget(_host(MoneyCard(ParentHome.fromJson(json).money)));
      expect(find.text(genericUnknown), findsOneWidget);
      expect(find.text('martian'), findsNothing);
    });
  });

  group('B-I3: one helper each', () {
    testWidgets('home latest exam percent uses the shared tone and format', (
      t,
    ) async {
      await t.pumpWidget(_host(LatestExamCard(_exam(percent: 85))));
      expect(_hasPill(t, '85%', MdPillTone.ok), isTrue);
      await t.pumpWidget(_host(LatestExamCard(_exam(percent: 72.5))));
      expect(_hasPill(t, '72.5%', MdPillTone.caution), isTrue);
      await t.pumpWidget(_host(LatestExamCard(_exam(percent: 40))));
      expect(_hasPill(t, '40%', MdPillTone.warn), isTrue);
    });

    testWidgets('the home money card uses the shared invoicePill', (t) async {
      for (final status in ['paid', 'partial', 'pending', 'overdue']) {
        final home = ParentHome.fromJson(parentHomeJson(invoiceStatus: status));
        await t.pumpWidget(_host(MoneyCard(home.money)));
        final (label, tone) = invoicePill(home.money.currentInvoice!);
        expect(_hasPill(t, label, tone), isTrue, reason: status);
      }
    });
  });

  group('minors', () {
    testWidgets('a cancelled invoice is muted by colour, never by Opacity', (
      t,
    ) async {
      final inv = FamilyInvoice.fromJson({
        ...(parentHomeJson()['money']! as Map)['currentInvoice']
                as Map<String, Object?>? ??
            {},
        'id': 'c1',
        'status': 'cancelled',
        'cancelReason': 'manual',
      });
      await t.pumpWidget(_host(InvoiceTile(inv)));
      expect(find.byType(Opacity), findsNothing);
      expect(find.text('ألغاها المدرس'), findsOneWidget);
    });

    testWidgets('a refund row shows a minus sign; a payment does not', (
      t,
    ) async {
      FamilyPayment pay(String kind) => FamilyPayment.fromJson({
        'id': 'p-$kind',
        'kind': kind,
        'month': kind == 'refund' ? null : '2026-12',
        'amount': '20.00',
        'method': null,
        'paidOn': '2026-12-01',
      });
      await t.pumpWidget(_host(PaymentTile(pay('refund'))));
      expect(find.text('−'), findsOneWidget);
      await t.pumpWidget(_host(PaymentTile(pay('payment'))));
      expect(find.text('−'), findsNothing);
    });
  });
}
