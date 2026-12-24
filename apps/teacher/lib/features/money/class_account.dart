import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/count_label.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../settings/billing_form.dart' show BillingDefaults;
import 'money_labels.dart';

/// `حصة`, `حصتين`, `8 حصص`, `12 حصة`.
String classesAr(int n) =>
    countAr(n, one: 'حصة', two: 'حصتين', few: 'حصص', many: 'حصة');

/// The same with «ال»: `الحصة`, `الحصتين`, `الـ 8 حصص`.
String theClassesAr(int n) => switch (n) {
  1 => 'الحصة',
  2 => 'الحصتين',
  _ => 'الـ ${classesAr(n)}',
};

/// What the teacher asks for [n] classes of [one] pound each. The price of a class is the price of the lot divided and rounded down, so
/// the lot comes back as he said it: 345 for 8, not 344.96.
Money classesPrice(Money one, int n) {
  final exact = one.piastres * n;
  final pound = (exact + 99) ~/ 100 * 100;
  return Money(n > 1 && pound - exact < n ? pound : exact);
}

/// The price of a class when [lot] pays for [n] of them: never more than the lot in the end, or a student who paid it all would owe a
/// few piastres.
Money classPriceOf(Money lot, int n) => Money(lot.piastres ~/ n);

/// How a group pays, in words: `250 ج.م في الشهر`, `50 ج.م للحصة`, `400 ج.م كل 8 حصص`. Null when no price is written.
String? groupPriceAr(GroupRow g, {String monthly = 'في الشهر'}) {
  final byClass = g.billingMode == BillingMode.perSession;
  final price = byClass ? g.pricePerSession : g.pricePerMonth;
  if (price == null || price.piastres == 0) return null;
  if (!byClass) return '${egp(price)} $monthly';
  final n = g.sessionsPerPayment;
  return n == 1
      ? '${egp(price)} للحصة'
      : '${egp(classesPrice(price, n))} كل ${classesAr(n)}';
}

/// The account of a student who pays by the class: what he owes for the classes he took, or how many of the ones to come he has paid.
/// The server spends what is paid ahead by itself; this only says where he stands, with what this phone has not sent yet.
class ClassAccount {
  const ClassAccount({
    required this.one,
    required this.together,
    required this.net,
  });

  /// What a class costs him, his discount off.
  final Money one;

  /// How many the teacher collects at once.
  final int together;

  /// What he paid over all he took; below zero, what he owes.
  final Money net;

  Money get owed => net.isNegative ? Money(-net.piastres) : Money.zero;

  /// The classes to come that are paid for.
  int get left => net.isNegative ? 0 : net.piastres ~/ one.piastres;

  /// The same as a figure on its own: `5 حصص`, `حصة واحدة`.
  String get leftFigure => left == 1 ? 'حصة واحدة' : classesAr(left);

  /// What the teacher asks for each time.
  Money get usual => classesPrice(one, together);

  /// The same account once [amount] more is paid.
  ClassAccount plus(Money amount) =>
      ClassAccount(one: one, together: together, net: net + amount);

  /// `حصة جاية`, `8 حصص جايين`: the classes he paid ahead.
  String get ahead => left == 1 ? 'حصة جاية' : '${classesAr(left)} جايين';

  /// The same at the door, once he is marked: the last class he had paid is when to ask for the next ones.
  String get atTheDoor => owed.piastres > 0
      ? 'عليه ${egp(owed)}'
      : left > 0
      ? 'مدفوع له $ahead'
      : 'دي آخر حصة مدفوعة';

  /// Where he stands, for a line under his name. Null when there is nothing worth a line: he pays each class at its time and owes none.
  String? get words => switch (this) {
    _ when owed.piastres > 0 => 'عليه ${egp(owed)}',
    _ when left > 0 => 'مدفوع له $ahead',
    _ when together > 1 => 'خلصت الحصص المدفوعة',
    _ => null,
  };
}

/// What a class costs [s] in [g]; null when he does not pay by the class, or pays nothing. The server's own rules (classPrice in
/// apps/api/src/money/pricing.ts): a discount of a fixed sum comes off the month once, so it says nothing about one class.
Money? classCost(StudentRow s, GroupRow? g, String siblingPercent) {
  if (g == null ||
      g.status == GroupStatus.deleted ||
      g.billingMode != BillingMode.perSession ||
      (s.isPrivate && s.customMonthlyFee != null)) {
    return null;
  }
  final price = (g.pricePerSession ?? Money.zero).piastres;
  // Percents to two decimals, as hundredths; the discount half up to the piastre.
  final percent = switch (s.discountType) {
    DiscountType.free => 10000,
    DiscountType.sibling => Money.parse(siblingPercent).piastres,
    DiscountType.custom when s.discountIsPercent => s.discountValue.piastres,
    _ => 0,
  };
  final net = price - (price * percent + 5000) ~/ 10000;
  return net > 0 ? Money(net) : null;
}

/// Works the account out from what the phone holds. Null for who does not pay by the class.
ClassAccount? classAccountOf(
  StudentRow s, {
  required GroupRow? group,
  required String siblingPercent,
  required List<InvoiceView> invoices,
  Money? credit,
  List<AttendanceEntry> marks = const [],
}) {
  final one = classCost(s, group, siblingPercent);
  if (one == null) return null;
  final live = [
    for (final v in invoices)
      if (v.row.status != InvoiceStatus.cancelled) v,
  ]..sort((a, b) => a.row.month.compareTo(b.row.month));
  // Who may not see payments has no credit on his phone: what is over in the newest month is it, since the server moves it there.
  var net =
      (credit ?? (live.isEmpty ? Money.zero : live.last.row.overpaid)).piastres;
  for (final v in live) {
    net -= v.displayRemaining.piastres;
    final over = v.displayCollected.piastres - v.displayNet.piastres;
    // What this phone collected and has not sent is not in the server's credit yet.
    if (over > v.row.overpaid.piastres) net += over - v.row.overpaid.piastres;
  }
  net -= one.piastres * _unsent(marks, invoices, group!.chargeAbsence);
  return ClassAccount(
    one: one,
    together: group.sessionsPerPayment,
    net: Money(net),
  );
}

/// The classes this phone has marked and not sent: what a month with such a mark counts to here, over what the server has billed it for.
/// Below zero when a mark was taken back.
int _unsent(
  List<AttendanceEntry> marks,
  List<InvoiceView> invoices,
  bool chargeAbsence,
) {
  final charged = {
    AttendanceStatus.present,
    AttendanceStatus.late,
    if (chargeAbsence) AttendanceStatus.absent,
  };
  final count = <String, int>{};
  final unsent = <String>{};
  for (final m in marks) {
    final month = m.row.date.substring(0, 7);
    if (m.pending) unsent.add(month);
    if (charged.contains(m.row.status)) count[month] = (count[month] ?? 0) + 1;
  }
  var classes = 0;
  for (final month in unsent) {
    var billed = 0;
    var byClass = true;
    for (final v in invoices) {
      if (v.row.month != month || v.isPlaceholder) continue;
      billed = v.row.sessionCount ?? 0;
      // A month that is billed whole, or that he cancelled, asks for no class.
      byClass =
          v.row.mode == BillingMode.perSession &&
          v.row.cancelReason != CancelReason.manual;
    }
    if (byClass) classes += (count[month] ?? 0) - billed;
  }
  return classes;
}

/// The account of [s] as the phone has it now. Null for who does not pay by the class, and when it cannot be read: nothing waits for it.
Future<ClassAccount?> readClassAccount(
  StudentRow s, {
  required MoneyAccess money,
  GroupsAccess? groups,
  ProfileAccess? profile,
  AttendanceAccess? attendance,
}) async {
  if (groups == null || s.groupId == null) return null;
  try {
    GroupRow? group;
    for (final e in await groups.watchAll().first) {
      if (e.group.id == s.groupId) group = e.group;
    }
    if (group?.billingMode != BillingMode.perSession) return null;
    return classAccountOf(
      s,
      group: group,
      siblingPercent:
          (await profile?.watch().first)?.billing.siblingDiscountPercent ??
          '${BillingDefaults.siblingDiscountPercent}',
      invoices: await money.invoices(studentId: s.id),
      credit: (await money.watchCredits().first)[s.id],
      marks: attendance == null
          ? const []
          : await attendance.watchStudent(s.id).first,
    );
  } on Object {
    return null;
  }
}

/// Builds with the account of [student], and again whenever something it is made of changes.
class ClassAccountBuilder extends StatefulWidget {
  const ClassAccountBuilder({
    super.key,
    required this.student,
    required this.money,
    required this.builder,
    this.groups,
    this.profile,
    this.attendance,
  });

  final StudentRow student;
  final MoneyAccess money;
  final GroupsAccess? groups;
  final ProfileAccess? profile;
  final AttendanceAccess? attendance;
  final Widget Function(BuildContext context, ClassAccount? account) builder;

  @override
  State<ClassAccountBuilder> createState() => _ClassAccountBuilderState();
}

class _ClassAccountBuilderState extends State<ClassAccountBuilder> {
  final _subs = <StreamSubscription<Object?>>[];
  ClassAccount? _account;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(ClassAccountBuilder old) {
    super.didUpdateWidget(old);
    if (old.student.id != widget.student.id || old.money != widget.money) {
      _stop();
      _listen();
    } else if (!identical(old.student, widget.student)) {
      _read();
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _listen() {
    final id = widget.student.id;
    for (final Stream<Object?>? s in [
      widget.money.watchInvoices(studentId: id),
      widget.money.watchCredits(),
      widget.groups?.watchAll(),
      widget.attendance?.watchStudent(id),
    ]) {
      if (s != null) _subs.add(s.listen((_) => _read(), onError: (_) {}));
    }
  }

  void _stop() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
  }

  Future<void> _read() async {
    final turn = ++_turn;
    final a = await readClassAccount(
      widget.student,
      money: widget.money,
      groups: widget.groups,
      profile: widget.profile,
      attendance: widget.attendance,
    );
    if (mounted && turn == _turn) setState(() => _account = a);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _account);
}
