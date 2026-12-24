import 'package:mudarris_api/mudarris_api.dart';

import '../../core/count_label.dart';
import '../../core/day_label.dart';
import '../../data/repos/cash_repository.dart';
import '../money/money_labels.dart';

/// What one person took.
typedef Taken = ({Money all, Money cash});

/// The drawer of a day or a month: what was taken, given back and spent.
class CashSums {
  CashSums(List<CashEntry> all, this.expenses)
    : entries = [
        for (final e in all)
          if (!e.undone) e,
      ],
      undone = [
        for (final e in all)
          if (e.undone) e,
      ];

  final List<CashEntry> entries;

  /// Payments that were written and then undone. In no sum: they are shown apart, so that none goes away unseen.
  final List<CashEntry> undone;
  final List<ExpenseRow> expenses;

  static Money _sum(Iterable<Money> all) =>
      all.fold(Money.zero, (s, m) => s + m);

  late final Money taken = _sum([
    for (final e in entries)
      if (!e.back) e.amount,
  ]);
  late final Money back = _sum([
    for (final e in entries)
      if (e.back) e.amount,
  ]);
  late final Money spent = _sum([for (final x in expenses) x.amount]);

  late final Money undoneSum = _sum([for (final e in undone) e.amount]);

  Money get net => taken - back - spent;

  late final Map<PaymentMethod, Money> byMethod = {
    for (final m in kCollectMethods)
      if (_sum([
            for (final e in entries)
              if (!e.back && _shown(e.method) == m) e.amount,
          ])
          case final s when s.piastres > 0)
        m: s,
  };

  /// A method a newer server may name is one of the others here.
  static PaymentMethod _shown(PaymentMethod? m) =>
      kCollectMethods.contains(m) ? m! : PaymentMethod.other;

  Money get cash => byMethod[PaymentMethod.cash] ?? Money.zero;

  /// The notes that should be in hand: what came as cash, without what went out again.
  Money get inHand => cash - back - spent;

  /// Who took how much, the most first. [me] is whoever is signed in: their unsent payments have no name yet.
  Map<String, Taken> byPerson(String me) {
    final out = <String, Taken>{};
    for (final e in entries) {
      if (e.back) continue;
      final who = (e.actorId ?? '').isEmpty ? me : e.actorId!;
      final had = out[who] ?? (all: Money.zero, cash: Money.zero);
      out[who] = (
        all: had.all + e.amount,
        cash: e.method == PaymentMethod.cash ? had.cash + e.amount : had.cash,
      );
    }
    final order = out.entries.toList()
      ..sort((a, b) => b.value.all.piastres.compareTo(a.value.all.piastres));
    return {for (final e in order) e.key: e.value};
  }

  /// What each day brought in, the latest first.
  late final Map<String, Money> byDay = () {
    final out = <String, Money>{};
    for (final e in entries) {
      if (e.back) continue;
      out[e.date] = (out[e.date] ?? Money.zero) + e.amount;
    }
    return {
      for (final d in out.keys.toList()..sort((a, b) => b.compareTo(a)))
        d: out[d]!,
    };
  }();

  /// How many students paid.
  int get payers => {
    for (final e in entries)
      if (!e.back) e.studentId,
  }.length;
}

const kExpenseCategories = [
  ExpenseCategory.rent,
  ExpenseCategory.staff,
  ExpenseCategory.printing,
  ExpenseCategory.transport,
  ExpenseCategory.other,
];

String expenseLabelAr(ExpenseCategory c) => switch (c) {
  ExpenseCategory.rent => 'إيجار',
  ExpenseCategory.staff => 'مرتبات',
  ExpenseCategory.printing => 'طباعة وورق',
  ExpenseCategory.transport => 'مواصلات',
  ExpenseCategory.other || ExpenseCategory.unknown => 'حاجة تانية',
};

/// A day's drawer in words, for the chat with the teacher or an assistant.
String daySummary(
  String date,
  CashSums s,
  Map<String, String> names,
  String me,
) {
  final people = s.byPerson(me);
  return [
    'تحصيل ${dayLabelAr(date)}',
    'اتحصّل: ${egp(s.taken)} من ${studentsAr(s.payers)}',
    for (final e in s.byMethod.entries)
      '${paymentMethodAr(e.key)}: ${egp(e.value)}',
    if (people.length > 1)
      for (final e in people.entries)
        '${names[e.key] ?? 'مساعد'}: ${egp(e.value.all)}',
    if (s.undone.isNotEmpty)
      'اتلغى بعد ما اتسجّل: ${paymentsAr(s.undone.length)}، ${egp(s.undoneSum)}',
    if (s.back.piastres > 0) 'رجع للأهالي: ${egp(s.back)}',
    if (s.spent.piastres > 0) 'مصروفات: ${egp(s.spent)}',
    if (s.back.piastres > 0 || s.spent.piastres > 0)
      'الكاش اللي المفروض موجود: ${egp(s.inHand)}',
  ].join('\n');
}
