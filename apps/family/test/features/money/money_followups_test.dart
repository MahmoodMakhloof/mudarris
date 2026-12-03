import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/money/invoice_tile.dart';
import 'package:mudarris_family/features/money/money_page.dart';
import 'package:mudarris_family/features/money/payment_tile.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

Map<String, Object?> _inv(
  String id,
  String month, {
  String status = 'pending',
  String remaining = '300.00',
}) => {
  'id': id,
  'month': month,
  'status': status,
  'mode': 'monthly',
  'sessionCount': null,
  'gross': '300.00',
  'discount': '0.00',
  'adjustmentsTotal': '0.00',
  'net': '300.00',
  'paid': '0.00',
  'remaining': remaining,
  'dueOn': '2026-12-31',
  'payBy': '2027-01-05',
  'cancelReason': null,
};

MoneyView _view(
  List<Map<String, Object?>> invoices, {
  String today = '2026-12-10',
}) => MoneyView.fromJson({
  'today': today,
  'creditBalance': '0.00',
  'outstandingTotal': '0.00',
  'invoices': invoices,
  'payments': <Object?>[],
});

Future<void> _pump(WidgetTester t, Widget w) => t.pumpWidget(
  MaterialApp(
    theme: MdTheme.light(),
    home: Scaffold(body: w),
  ),
);

void main() {
  group('contactMonth: oldest unpaid, not in the future, vs server today', () {
    test('picks the oldest unpaid even when the list is newest first', () {
      final v = _view([
        _inv('a', '2026-12'),
        _inv('b', '2026-10'),
        _inv('c', '2026-11'),
      ]);
      expect(contactMonth(v), 'أكتوبر');
    });
    test('skips paid, cancelled and future invoices', () {
      final v = _view([
        _inv('a', '2026-08', status: 'paid', remaining: '0.00'),
        _inv('b', '2026-09', status: 'cancelled'),
        _inv('c', '2027-02'),
        _inv('d', '2026-12'),
      ]);
      expect(contactMonth(v), 'ديسمبر');
    });
    test('no eligible invoice: the server today month', () {
      final v = _view([_inv('c', '2027-02')], today: '2026-12-10');
      expect(contactMonth(v), 'ديسمبر');
    });
  });

  group('unknown enums show a generic Arabic label', () {
    test('invoice status', () {
      final i = FamilyInvoice.fromJson({
        ..._inv('a', '2026-12'),
        'status': 'weird',
      });
      expect(invoicePill(i).$1, genericUnknown);
      expect(genericUnknown, 'غير معروف');
    });
    test('payment kind', () {
      expect(paymentKindLabel(FamilyPaymentKind.unknown), genericUnknown);
    });
  });

  testWidgets('an overdue remaining amount is painted in the warning colour', (
    t,
  ) async {
    final i = FamilyInvoice.fromJson(_inv('a', '2026-11', status: 'overdue'));
    await _pump(t, InvoiceTile(i));
    final warn = MdColors.of(t.element(find.byType(InvoiceTile))).warn;
    final remaining = t.widget<Text>(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is AmountText && w.color == warn),
        matching: find.byType(Text),
      ),
    );
    expect(remaining.style?.color, warn);
  });

  testWidgets('a pending remaining amount keeps the normal colour', (t) async {
    final i = FamilyInvoice.fromJson(_inv('a', '2026-12'));
    await _pump(t, InvoiceTile(i));
    final warn = MdColors.of(t.element(find.byType(InvoiceTile))).warn;
    expect(
      find.byWidgetPredicate((w) => w is AmountText && w.color == warn),
      findsNothing,
    );
  });
}
