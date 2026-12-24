import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../settings/billing_form.dart' show BillingDefaults;
import 'class_account.dart';
import 'money_labels.dart';
import 'receipt_share.dart';

/// What a successful collect recorded, so the caller can offer a receipt.
class CollectedPayment {
  const CollectedPayment({
    required this.amount,
    required this.month,
    required this.method,
  });

  final Money amount;
  final String month;
  final PaymentMethod method;
}

/// Opens the collect sheet over the ROOT navigator and resolves to what was
/// collected, or null when cancelled. The sheet pops with its own builder
/// context, so it is safe inside a shell branch.
Future<CollectedPayment?> showCollectPaymentSheet(
  BuildContext context, {
  required MoneyAccess money,
  required String studentId,
  required String studentName,
  required String month,
  Money? remaining,
  UsualPrice? usual,
  ClassAccount? account,
  Future<MonthFigures> Function(String month)? figures,
}) => showModalBottomSheet<CollectedPayment>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  clipBehavior: Clip.antiAlias,
  builder: (sheetContext) => Padding(
    // Above the keyboard.
    padding: EdgeInsets.only(
      bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
    ),
    child: CollectPaymentSheet(
      money: money,
      studentId: studentId,
      studentName: studentName,
      month: month,
      remaining: remaining,
      usual: usual,
      account: account,
      figures: figures,
    ),
  ),
);

/// The collect form: amount (Arabic digits welcome), method, note. Validation
/// mirrors the strict `payment.record` schema and happens in the repository; the
/// sheet shows its Arabic message. There is no tenant-status check anywhere (the
/// server never refuses money).
class CollectPaymentSheet extends StatefulWidget {
  const CollectPaymentSheet({
    super.key,
    required this.money,
    required this.studentId,
    required this.studentName,
    required this.month,
    this.remaining,
    this.usual,
    this.account,
    this.figures,
  });

  final MoneyAccess money;
  final String studentId;
  final String studentName;
  final String month;
  final Money? remaining;

  /// What this student usually pays, offered in one tap: the month while there is no invoice to read the rest from, or the classes a
  /// student who pays by the class pays at once.
  final UsualPrice? usual;

  /// Where a student who pays by the class stands; null for everybody else.
  final ClassAccount? account;

  /// The same for another month, when the teacher steps to it.
  final Future<MonthFigures> Function(String month)? figures;

  @override
  State<CollectPaymentSheet> createState() => _CollectPaymentSheetState();
}

class _CollectPaymentSheetState extends State<CollectPaymentSheet> {
  late Money? _remaining = widget.remaining;
  late UsualPrice? _usual = widget.usual;
  late ClassAccount? _account = widget.account;

  /// Most pay all that is left, or the classes they always pay at once, so it is typed already, and selected: a digit replaces it.
  late String _filled = _start();
  late final _amount = TextEditingController(text: _filled)
    ..selection = TextSelection(baseOffset: 0, extentOffset: _filled.length);

  String _start() {
    final left = _remaining ?? Money.zero;
    final account = _account;
    // Eight classes at once cover the ones he owes too, unless he owes more than that.
    final sum =
        account != null &&
            account.together > 1 &&
            account.usual.piastres > left.piastres
        ? account.usual
        : left;
    return sum.piastres <= 0 ? '' : plainAmount(sum);
  }

  /// The keyboard comes by itself only for an amount that has to be typed. With the rest written in already, or the price a tap
  /// away, it would only cover how he pays.
  late final bool _mustType = _filled.isEmpty && _usual == null;
  late final _amountFocus = FocusNode()..addListener(_onAmountFocus);

  /// A touch puts the cursor inside what was written in for him; the next digit replaces it all the same.
  void _onAmountFocus() {
    if (!_amountFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _filled.isEmpty || _amount.text != _filled) return;
      _amount.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _filled.length,
      );
    });
  }

  /// Another month has its own rest and its own price. What the teacher typed himself stays.
  Future<void> _step(int by) async {
    final month = shiftMonth(_month, by);
    setState(() => _month = month);
    final f = await widget.figures?.call(month);
    if (f == null || !mounted || _month != month) return;
    setState(() {
      _remaining = f.remaining;
      _usual = f.usual;
      _account = f.account;
      final was = _filled;
      _filled = _start();
      if (_amount.text == was) _amount.text = _filled;
    });
  }

  /// `180`, or `180.50`.
  final _note = TextEditingController();
  late String _month = widget.month;
  PaymentMethod _method = PaymentMethod.cash;
  String? _error;
  String? _noteError;
  bool _busy = false;

  /// Set once the payment is saved: the tick shows, then the sheet closes.
  CollectedPayment? _done;

  @override
  void dispose() {
    _amountFocus.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    // One tap, one command: a second tap while the first is in flight is ignored.
    if (_busy) return;
    final Money amount;
    try {
      amount = parseAmountInput(_amount.text);
    } on CollectInputError catch (e) {
      setState(() => _error = e.message);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _noteError = null;
    });
    try {
      await widget.money.collect(
        studentId: widget.studentId,
        month: _month,
        amount: _amount.text,
        method: _method,
        note: _note.text,
      );
    } on CollectInputError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.field == 'note') {
          _noteError = e.message;
        } else {
          _error = e.message;
        }
      });
      return;
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'الدفعة متسجّلتش. جرّب تاني.';
      });
      return;
    }
    if (!mounted) return;
    final done = CollectedPayment(
      amount: amount,
      month: _month,
      method: _method,
    );
    if (mdReduceMotion(context)) {
      Navigator.of(context).pop(done);
    } else {
      setState(() => _done = done);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final remaining = _remaining;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'تحصيل دفعة',
      child: AnimatedSize(
        duration: mdDuration(context, MdMotion.base),
        curve: MdMotion.easing,
        alignment: Alignment.topCenter,
        child: _done == null ? _form(c, remaining) : _saved(c, _done!),
      ),
    );
  }

  Widget _saved(MdColors c, CollectedPayment done) => Padding(
    key: const Key('collectSaved'),
    padding: const EdgeInsetsDirectional.fromSTEB(24, 36, 24, 44),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MdSuccessCheck(
          onDone: () {
            if (mounted) Navigator.of(context).pop(done);
          },
        ),
        const SizedBox(height: MdSpace.s4),
        SizedBox(
          width: double.infinity,
          child: Text(
            'اتحصّل ${egp(done.amount)}',
            textAlign: TextAlign.center,
            style: MdType.titleL.copyWith(color: c.text),
          ),
        ),
        Text(
          widget.studentName,
          style: MdType.bodyS.copyWith(color: c.textMuted),
        ),
      ],
    ),
  );

  /// What is typed so far, or null while it is not an amount.
  Money? get _typed {
    try {
      return parseAmountInput(_amount.text);
    } on CollectInputError {
      return null;
    }
  }

  Widget _form(MdColors c, Money? remaining) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Flexible(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MdBand(
                section: MdSection.money,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 18, 16, 16),
                child: _Head(
                  student: widget.studentName,
                  month: _month,
                  remaining: remaining,
                  onClose: _busy ? null : () => Navigator.of(context).pop(),
                  onStep: _busy ? null : _step,
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (remaining != null && remaining.piastres > 0) ...[
                      _Covered(remaining: remaining, typed: _typed),
                      const SizedBox(height: MdSpace.s4),
                    ],
                    ..._fields(c, remaining),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      // Always over the keyboard: an amount is typed and collected without putting the keyboard away first.
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 16),
        child: MdButton(
          key: const Key('collectConfirm'),
          label: _typed == null ? 'تحصيل' : 'تحصيل ${egp(_typed!)}',
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
      ),
    ],
  );

  /// What the typed amount does beyond the month: nobody has to wonder where the rest of it went.
  String? get _effect {
    final typed = _typed;
    if (typed == null || typed.piastres <= 0) return null;
    if (_account case final account?) {
      final after = account.plus(typed);
      return after.owed.piastres > 0
          ? 'هيفضل عليه ${egp(after.owed)}.'
          : after.left == 0
          ? 'كده مفيش عليه حاجة.'
          : 'كده مدفوع له ${after.ahead}، وبتتخصم لوحدها.';
    }
    final asked = _remaining ?? _usual?.price;
    final over = typed.piastres - (asked?.piastres ?? typed.piastres);
    if (over <= 0) return null;
    return over == typed.piastres
        ? 'الشهر ده مدفوع. المبلغ هيتخصم لوحده من أول شهر عليه.'
        : 'الزيادة ${egp(Money(over))} هتتخصم لوحدها من أول شهر عليه.';
  }

  /// The one other amount he may want, inside the box: what is owed, or what he usually pays.
  Widget? get _offer {
    final left = _remaining;
    final rest = left != null && left.piastres > 0 ? left : null;
    final usual = _usual != null && _usual!.price.piastres > 0 ? _usual : null;
    final typed = _amount.text;
    if (rest != null && (usual == null || typed == plainAmount(usual.price))) {
      return _fill(
        'fillRemaining',
        _account == null ? 'المتبقي كله' : 'اللي عليه ${rest.display()}',
        rest,
      );
    }
    return usual == null
        ? null
        : _fill(
            'fillUsual',
            '${usual.name} ${usual.price.display()}',
            usual.price,
          );
  }

  Widget _fill(String key, String label, Money amount) => TextButton(
    key: Key(key),
    onPressed: _busy
        ? null
        : () => setState(() => _amount.text = plainAmount(amount)),
    child: Text(label),
  );

  List<Widget> _fields(MdColors c, Money? remaining) => [
    MdTextField(
      key: const Key('amountField'),
      label: 'المبلغ (جنيه)',
      controller: _amount,
      error: _error,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textDirection: TextDirection.ltr,
      enabled: !_busy,
      focusNode: _amountFocus,
      autofocus: _mustType,
      suffix: _offer,
      onChanged: (_) => setState(() => _error = null),
    ),
    if (_effect case final effect?) ...[
      const SizedBox(height: MdSpace.s2),
      Text(
        effect,
        key: const Key('payNote'),
        style: MdType.bodyS.copyWith(color: c.textMuted),
      ),
    ],
    const SizedBox(height: MdSpace.s4),
    Text(
      'طريقة الدفع',
      style: MdType.bodyS.copyWith(color: c.text, fontWeight: FontWeight.w700),
    ),
    const SizedBox(height: MdSpace.s2),
    Row(
      children: [
        for (final (i, m) in kCollectMethods.indexed) ...[
          if (i > 0) const SizedBox(width: MdSpace.s2),
          Expanded(
            child: _Method(
              key: Key('method:${m.wire}'),
              method: m,
              selected: _method == m,
              onTap: _busy ? null : () => setState(() => _method = m),
            ),
          ),
        ],
      ],
    ),
    const SizedBox(height: MdSpace.s4),
    MdTextField(
      key: const Key('noteField'),
      label: 'ملاحظة (اختياري)',
      controller: _note,
      error: _noteError,
      enabled: !_busy,
    ),
  ];
}

/// Who pays, for which month, and what is owed, in figures on the money band.
class _Head extends StatelessWidget {
  const _Head({
    required this.student,
    required this.month,
    required this.remaining,
    required this.onClose,
    required this.onStep,
  });

  final String student;
  final String month;
  final Money? remaining;
  final VoidCallback? onClose;
  final ValueChanged<int>? onStep;

  @override
  Widget build(BuildContext context) {
    final on = MdSection.money.on;
    final owed = remaining;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'تحصيل دفعة',
                    style: MdType.bodyStrong.copyWith(color: on),
                  ),
                  Text(
                    student,
                    key: const Key('collectStudent'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MdType.headline.copyWith(color: on, height: 1.3),
                  ),
                ],
              ),
            ),
            MdHeaderButton(
              key: const Key('collectCancel'),
              tooltip: 'إلغاء',
              icon: Icons.close_rounded,
              onTap: onClose,
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s3),
        Row(
          children: [
            MdHeaderButton(
              key: const Key('prevMonth'),
              tooltip: 'الشهر اللي قبله',
              icon: Icons.chevron_left_rounded,
              onTap: onStep == null ? null : () => onStep!(-1),
            ),
            Expanded(
              child: Text(
                monthLabelAr(month),
                key: const Key('collectMonth'),
                textAlign: TextAlign.center,
                style: MdType.titleM.copyWith(color: on),
              ),
            ),
            MdHeaderButton(
              key: const Key('nextMonth'),
              tooltip: 'الشهر اللي بعده',
              icon: Icons.chevron_right_rounded,
              onTap: onStep == null ? null : () => onStep!(1),
            ),
          ],
        ),
        if (owed != null && owed.piastres > 0) ...[
          const SizedBox(height: MdSpace.s1),
          Text('المتبقي', style: MdType.bodyStrong.copyWith(color: on)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: MdRollingText(
              egp(owed),
              key: const Key('collectRemaining'),
              smallUnit: true,
              style: MdType.hero.copyWith(color: on),
            ),
          ),
        ],
      ],
    );
  }
}

/// How much of what is owed the typed amount covers, live.
class _Covered extends StatelessWidget {
  const _Covered({required this.remaining, required this.typed});

  final Money remaining;
  final Money? typed;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final pays = (typed?.piastres ?? 0).clamp(0, remaining.piastres);
    return MdStackedBar(
      height: 18,
      semanticsLabel: 'هيتدفع ${egp(Money(pays))} من ${egp(remaining)}',
      segments: [
        (value: pays, color: c.ok),
        (value: remaining.piastres - pays, color: c.cautionFill),
      ],
    );
  }
}

class _Method extends StatelessWidget {
  const _Method({
    super.key,
    required this.method,
    required this.selected,
    required this.onTap,
  });

  final PaymentMethod method;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final icon = switch (method) {
      PaymentMethod.cash => Icons.payments_outlined,
      PaymentMethod.instapay => Icons.swap_horiz_rounded,
      PaymentMethod.wallet => Icons.phone_android_rounded,
      _ => Icons.more_horiz_rounded,
    };
    final ink = selected ? c.primaryText : c.text;
    final radius = BorderRadius.circular(MdRadius.xl);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: mdDuration(context, const Duration(milliseconds: 220)),
          height: 70,
          decoration: BoxDecoration(
            color: selected ? c.primarySoft : c.surface,
            borderRadius: radius,
            border: Border.all(
              color: selected ? c.primary : c.outline,
              width: selected ? 2 : 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 23, color: ink),
              const SizedBox(height: 3),
              Text(
                paymentMethodAr(method),
                maxLines: 1,
                style: MdType.bodyS.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the sheet starts a month with: what is left of its invoice, or, before there is one, what the month costs. By the class: what is
/// owed whatever the month, what is paid at once, and the whole account.
typedef MonthFigures = ({
  Money? remaining,
  UsualPrice? usual,
  ClassAccount? account,
});

/// What a month costs, and what to call it: half the price he set needs a word, or it looks like a mistake.
typedef UsualPrice = ({Money price, String name});

Future<MonthFigures> monthFigures({
  required MoneyAccess money,
  required StudentRow student,
  required String month,
  GroupsAccess? groups,
  ProfileAccess? profile,
  AttendanceAccess? attendance,
}) async {
  try {
    final account = await readClassAccount(
      student,
      money: money,
      groups: groups,
      profile: profile,
      attendance: attendance,
    );
    if (account != null) {
      return (
        remaining: account.owed,
        usual: (price: account.usual, name: classesAr(account.together)),
        account: account,
      );
    }
    final v = await money.invoices(studentId: student.id, month: month);
    if (v.isNotEmpty && !v.first.isPlaceholder) {
      return (remaining: v.first.displayRemaining, usual: null, account: null);
    }
    return (
      remaining: null,
      usual: await _monthPrice(money, student, month, groups, profile),
      account: null,
    );
  } on Object {
    // Without them the amount is typed by hand.
    return (remaining: null, usual: null, account: null);
  }
}

/// What a month costs [s] before anything is billed, by the server's own rules
/// (apps/api/src/money/pricing.ts): the private fee or the group's price, half
/// of it for who joined late in that very month, and then the month's share in
/// the calendar. Null when only the server can tell (a discount), when the group
/// pays by the class, and for a month off.
Future<UsualPrice?> _monthPrice(
  MoneyAccess money,
  StudentRow s,
  String month,
  GroupsAccess? groups,
  ProfileAccess? profile,
) async {
  if (s.discountType != DiscountType.none) return null;
  var price = s.isPrivate ? s.customMonthlyFee : null;
  if (price == null) {
    if (groups == null || s.groupId == null) return null;
    for (final e in await groups.watchAll().first) {
      if (e.group.id == s.groupId &&
          e.group.billingMode == BillingMode.monthly) {
        price = e.group.pricePerMonth;
      }
    }
    if (price == null) return null;
  }
  var name = 'سعر الشهر';
  final joined = s.joinDate;
  if (joined != null && joined.startsWith(month)) {
    final from =
        (await profile?.watch().first)?.billing.halfMonthThreshold ??
        BillingDefaults.halfMonthThreshold;
    if (int.parse(joined.substring(8, 10)) >= from) {
      price = Money((price.piastres + 1) ~/ 2);
      name = 'نص الشهر';
    }
  }
  final share = (await money.watchCalendar().first)[month] ?? 100;
  if (share == 100) return (price: price, name: name);
  if (share == 0) return null;
  // To the piastre and then to the pound, each half up, like the server.
  final piastres = (price.piastres * share + 50) ~/ 100;
  return (
    price: Money((piastres + 50) ~/ 100 * 100),
    name: name == 'نص الشهر' ? '$share% من نص الشهر' : '$share% من الشهر',
  );
}

/// Collects from [student] for the current month: a payment in hand, whatever the invoices say. The sheet starts with what
/// the month still owes when there is an invoice, and offers the usual price when there is none.
Future<void> collectThisMonth(
  BuildContext context, {
  required MoneyAccess money,
  required StudentRow student,
  GroupsAccess? groups,
  ProfileAccess? profile,
  AttendanceAccess? attendance,
  TeacherCopy? copy,
  LinkLauncher? launch,
}) async {
  final month = (await money.today()).substring(0, 7);
  if (!context.mounted) return;
  await runCollectFlow(
    context,
    money: money,
    student: student,
    month: month,
    groups: groups,
    profile: profile,
    attendance: attendance,
    copy: copy,
    launch: launch,
  );
}

/// Collect, then offer a WhatsApp receipt when the teacher's title is known. The
/// receipt's "remaining" is read back from the invoice (it already includes this
/// payment as pending), never subtracted twice.
Future<void> runCollectFlow(
  BuildContext context, {
  required MoneyAccess money,
  required StudentRow student,
  required String month,
  Money? remaining,
  GroupsAccess? groups,
  ProfileAccess? profile,
  AttendanceAccess? attendance,
  TeacherCopy? copy,
  LinkLauncher? launch,
}) async {
  // The receipt is a WhatsApp message: only with send_whatsapp. Read before the
  // awaits (`context.can` watches, which is only allowed while building).
  final canSend = context.canNow(kSendWhatsapp);
  Future<MonthFigures> figures(String month) => monthFigures(
    money: money,
    student: student,
    month: month,
    groups: groups,
    profile: profile,
    attendance: attendance,
  );
  final known = await figures(month);
  // By the class the whole account is asked for, whichever month's row was touched.
  final first = remaining == null || known.account != null
      ? known
      : (remaining: remaining, usual: null, account: null);
  if (!context.mounted) return;
  final done = await showCollectPaymentSheet(
    context,
    money: money,
    studentId: student.id,
    studentName: student.name,
    month: month,
    remaining: first.remaining,
    usual: first.usual,
    account: first.account,
    figures: figures,
  );
  if (done == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  assert(
    messenger != null,
    'runCollectFlow needs a ScaffoldMessenger above it to confirm the payment',
  );
  if (messenger == null) return;
  final title = copy;
  final said = 'اتسجّل ${egp(done.amount)}';
  if (title == null || !canSend) {
    messenger.showSnackBar(SnackBar(content: Text(said)));
    return;
  }
  Future<void> sendReceipt() async {
    // Known only from a REAL invoice that was read successfully.
    Money? left;
    try {
      final v = await money.invoices(studentId: student.id, month: done.month);
      if (v.isNotEmpty && !v.first.isPlaceholder) {
        left = v.first.displayRemaining;
      }
    } on Object {
      // Without the balance the receipt still states what was paid.
    }
    // The account as it stood, and this payment on it: the classes since then are not on this receipt.
    final account = first.account?.plus(done.amount);
    final hasGuardian =
        receiptUri(
          student: student,
          month: done.month,
          amount: done.amount,
          remaining: left,
          copy: title,
          account: account,
        ) !=
        null;
    var opened = false;
    try {
      opened = await shareReceiptWhatsApp(
        student: student,
        month: done.month,
        amount: done.amount,
        remaining: left,
        copy: title,
        account: account,
        launch: launch,
      );
    } on Object {
      opened = false;
    }
    if (!opened) {
      // Two different failures: no valid guardian number, or the
      // number is fine and the launch itself failed.
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            hasGuardian
                ? 'واتساب مفتحش. اتأكد إنه متسطّب وجرّب تاني.'
                : 'مفيش رقم ولي أمر صحيح للطالب ده. ضيفه من بيانات الطالب.',
          ),
        ),
      );
    }
  }

  messenger.showSnackBar(
    mdActionSnackBar(
      message: said,
      action: SnackBarAction(label: 'إرسال إيصال', onPressed: sendReceipt),
    ),
  );
}
