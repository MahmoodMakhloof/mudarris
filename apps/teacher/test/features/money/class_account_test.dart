import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/attendance_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/features/money/class_account.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';

const _s = '00000000-0000-4000-8000-0000000000a1';
const _g = '00000000-0000-4000-8000-0000000000e1';

GroupRow groupRow([Map<String, dynamic> over = const {}]) => GroupRow.fromJson({
  ...groupJson(_g),
  'billingMode': 'per_session',
  'pricePerSession': '50.00',
  'sessionsPerPayment': 8,
  ...over,
});

StudentRow student([Map<String, dynamic> over = const {}]) =>
    StudentRow.fromJson({...studentJson(_s, groupId: _g), ...over});

/// An invoice by the class: [count] classes, [collected] paid, the rest over.
InvoiceView byClass(
  String month,
  int count, {
  String collected = '0.00',
  String overpaid = '0.00',
  String pending = '0.00',
  Map<String, dynamic> over = const {},
}) {
  final net = Money(5000 * count);
  final base = invoiceView(
    _s,
    month,
    net: net.toWire(),
    collected: collected,
    pending: pending,
  );
  final row = InvoiceRow.fromJson({
    ...base.row.raw,
    'mode': 'per_session',
    'sessionCount': count,
    'overpaid': overpaid,
    ...over,
  });
  return InvoiceView(
    row: row,
    pendingCollected: base.pendingCollected,
    displayCollected: base.displayCollected,
    displayRemaining: base.displayRemaining,
    overdue: false,
    pendingCount: base.pendingCount,
    displayNet: base.displayNet,
  );
}

ClassAccount? account({
  Map<String, dynamic> s = const {},
  Map<String, dynamic> g = const {},
  List<InvoiceView> invoices = const [],
  String? credit,
  List<AttendanceEntry> marks = const [],
}) => classAccountOf(
  student(s),
  group: groupRow(g),
  siblingPercent: '20.00',
  invoices: invoices,
  credit: credit == null ? null : Money.parse(credit),
  marks: marks,
);

AttendanceEntry mark(
  String date,
  AttendanceStatus status, {
  bool pending = false,
}) => attendanceEntry(_s, _g, date, status, pending: pending);

void main() {
  test('classes are counted the way they are said', () {
    expect(
      [
        for (final n in [1, 2, 3, 8, 10, 12]) classesAr(n),
      ],
      ['حصة', 'حصتين', '3 حصص', '8 حصص', '10 حصص', '12 حصة'],
    );
    expect(theClassesAr(8), 'الـ 8 حصص');
    expect(theClassesAr(2), 'الحصتين');
  });

  test(
    'the price of a lot comes back as it was said, and a class never costs more than its share',
    () {
      for (final n in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 16, 30, 60]) {
        for (var pounds = 1; pounds <= 3000; pounds += 7) {
          final lot = Money(pounds * 100);
          final one = classPriceOf(lot, n);
          expect(classesPrice(one, n), lot, reason: '$pounds for $n');
          expect(one.piastres * n, lessThanOrEqualTo(lot.piastres));
        }
      }
      // Half a pound is a price too.
      expect(
        classesPrice(classPriceOf(Money.parse('100.50'), 2), 2).toWire(),
        '100.50',
      );
      expect(classesPrice(Money.parse('50.25'), 1).toWire(), '50.25');
    },
  );

  test('how a group pays, in words', () {
    expect(groupPriceAr(groupRow()), '400 ج.م كل 8 حصص');
    expect(groupPriceAr(groupRow({'sessionsPerPayment': 1})), '50 ج.م للحصة');
    expect(groupPriceAr(groupRow({'pricePerSession': '0.00'})), isNull);
    expect(groupPriceAr(GroupRow.fromJson(groupJson(_g))), '250 ج.م في الشهر');
  });

  group('what a class costs him', () {
    final cases = <(Map<String, dynamic>, String?)>[
      ({}, '50.00'),
      ({'discountType': 'sibling'}, '40.00'),
      (
        {
          'discountType': 'custom',
          'discountValue': '33.33',
          'discountIsPercent': true,
        },
        '33.33',
      ),
      // A fixed sum comes off the month once, so a class says nothing about it.
      (
        {
          'discountType': 'custom',
          'discountValue': '30.00',
          'discountIsPercent': false,
        },
        '50.00',
      ),
      ({'discountType': 'free'}, null),
      ({'isPrivate': true, 'customMonthlyFee': '600.00'}, null),
    ];
    for (final (s, cost) in cases) {
      test(
        '$s',
        () =>
            expect(classCost(student(s), groupRow(), '20.00')?.toWire(), cost),
      );
    }
    test('nothing by the class in a monthly group, or none', () {
      expect(
        classCost(student(), GroupRow.fromJson(groupJson(_g)), '20.00'),
        isNull,
      );
      expect(classCost(student(), null, '20.00'), isNull);
    });
  });

  group('where he stands', () {
    test('eight paid, three taken: five to come', () {
      final a = account(
        invoices: [
          byClass('2026-12', 3, collected: '400.00', overpaid: '250.00'),
        ],
        credit: '250.00',
      )!;
      expect((a.left, a.owed), (5, Money.zero));
      expect(a.words, 'مدفوع له 5 حصص جايين');
      expect(a.usual.toWire(), '400.00');
      // Somebody who may not see payments has no credit on his phone: the newest month says the same.
      expect(
        account(
          invoices: [
            byClass('2026-12', 3, collected: '400.00', overpaid: '250.00'),
          ],
        )!.left,
        5,
      );
    });

    test('all of them taken, and then one more', () {
      final done = account(
        invoices: [byClass('2026-12', 8, collected: '400.00')],
      )!;
      expect((done.left, done.owed), (0, Money.zero));
      expect(done.words, 'خلصت الحصص المدفوعة');
      expect(done.atTheDoor, 'دي آخر حصة مدفوعة');
      final over = account(
        invoices: [byClass('2026-12', 9, collected: '400.00')],
      )!;
      expect(over.owed.toWire(), '50.00');
      expect(over.words, 'عليه 50 ج.م');
      expect(over.plus(over.usual).left, 7);
      expect(over.plus(over.usual).words, 'مدفوع له 7 حصص جايين');
    });

    test('an older month he still owes is owed too, whole months included', () {
      final a = account(
        invoices: [
          invoiceView(
            _s,
            '2026-10',
            net: '250.00',
            collected: '100.00',
            status: 'partial',
          ),
          byClass('2026-12', 2, collected: '100.00'),
        ],
      )!;
      expect(a.owed.toWire(), '150.00');
      // One he cancelled is not.
      expect(
        account(
          invoices: [
            byClass(
              '2026-11',
              4,
              over: {
                'status': 'cancelled',
                'cancelReason': 'manual',
                'remaining': '0.00',
              },
            ),
          ],
        )!.owed,
        Money.zero,
      );
    });

    test(
      'what this phone has not sent counts already: the money and the classes',
      () {
        // Paid 400 a minute ago, nothing sent.
        final paid = account(
          invoices: [byClass('2026-12', 1, pending: '400.00')],
        )!;
        expect(paid.left, 7);
        // And with a class marked after the last word from the server.
        List<AttendanceEntry> marks(int sent, int unsent) => [
          for (var d = 1; d <= sent; d++)
            mark('2026-12-0$d', AttendanceStatus.present),
          for (var d = sent + 1; d <= sent + unsent; d++)
            mark('2026-12-0$d', AttendanceStatus.late, pending: true),
        ];
        final invoices = [
          byClass('2026-12', 2, collected: '400.00', overpaid: '300.00'),
        ];
        expect(
          account(
            invoices: invoices,
            credit: '300.00',
            marks: marks(2, 0),
          )!.left,
          6,
        );
        expect(
          account(
            invoices: invoices,
            credit: '300.00',
            marks: marks(2, 1),
          )!.left,
          5,
        );
        // The first class of a month that has no invoice yet.
        expect(
          account(
            invoices: invoices,
            credit: '300.00',
            marks: [
              mark('2027-01-02', AttendanceStatus.present, pending: true),
            ],
          )!.left,
          5,
        );
        // A mark that only changes does not count twice, and one taken back gives its class back.
        expect(
          account(
            invoices: invoices,
            credit: '300.00',
            marks: [
              mark('2026-12-01', AttendanceStatus.present),
              mark('2026-12-02', AttendanceStatus.late, pending: true),
            ],
          )!.left,
          6,
        );
        expect(
          account(
            invoices: invoices,
            credit: '300.00',
            marks: [
              mark('2026-12-01', AttendanceStatus.present),
              mark('2026-12-02', AttendanceStatus.absent, pending: true),
            ],
          )!.left,
          7,
        );
      },
    );

    test('a missed class counts only where the teacher counts it', () {
      final marks = [
        mark('2026-12-02', AttendanceStatus.absent, pending: true),
      ];
      final invoices = [
        byClass('2026-12', 0, collected: '400.00', overpaid: '400.00'),
      ];
      expect(
        account(invoices: invoices, credit: '400.00', marks: marks)!.left,
        8,
      );
      expect(
        account(
          g: {'chargeAbsence': true},
          invoices: invoices,
          credit: '400.00',
          marks: marks,
        )!.left,
        7,
      );
    });

    test('who pays each class at its time and owes none has no line', () {
      final a = account(
        g: {'sessionsPerPayment': 1},
        invoices: [byClass('2026-12', 2, collected: '100.00')],
      )!;
      expect(a.words, isNull);
      expect(account(s: {'discountType': 'free'}), isNull);
    });
  });

  testWidgets('the account follows what changes', (tester) async {
    final money = FakeMoneyAccess(
      initial: [byClass('2026-12', 3, collected: '400.00', overpaid: '250.00')],
    )..credits = {_s: Money.parse('250.00')};
    final attendance = FakeAttendanceAccess();
    final groups = FakeGroupsAccess([GroupEntry(groupRow(), pending: false)]);
    ClassAccount? seen;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: ClassAccountBuilder(
          student: student(),
          money: money,
          groups: groups,
          profile: FakeProfileAccess(),
          attendance: attendance,
          builder: (_, a) {
            seen = a;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seen?.left, 5);
    money
      ..views = [byClass('2026-12', 4, collected: '400.00', overpaid: '200.00')]
      ..credits = {_s: Money.parse('200.00')}
      ..notify();
    await tester.pumpAndSettle();
    expect(seen?.left, 4);
    groups
      ..entries = [GroupEntry(GroupRow.fromJson(groupJson(_g)), pending: false)]
      ..notify();
    await tester.pumpAndSettle();
    expect(seen, isNull);
  });
}
