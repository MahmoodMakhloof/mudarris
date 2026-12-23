import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/money_repository.dart';
import '../auth/auth_cubit.dart';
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
}) => showModalBottomSheet<CollectedPayment>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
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
  });

  final MoneyAccess money;
  final String studentId;
  final String studentName;
  final String month;
  final Money? remaining;

  @override
  State<CollectPaymentSheet> createState() => _CollectPaymentSheetState();
}

class _CollectPaymentSheetState extends State<CollectPaymentSheet> {
  final _amount = TextEditingController();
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
        _error = 'تعذّر حفظ الدفعة. حاول مرة أخرى.';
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
    final remaining = widget.remaining;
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

  Widget _form(MdColors c, Money? remaining) => SingleChildScrollView(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: c.outline,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'تحصيل دفعة',
                    style: MdType.titleL.copyWith(color: c.text),
                  ),
                  Text(
                    widget.studentName,
                    key: const Key('collectStudent'),
                    style: MdType.bodyS.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
            IconButton.outlined(
              key: const Key('collectCancel'),
              tooltip: 'إلغاء',
              style: IconButton.styleFrom(
                side: BorderSide(color: c.hairline),
                minimumSize: const Size(44, 44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MdRadius.md),
                ),
              ),
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        Row(
          children: [
            IconButton(
              key: const Key('prevMonth'),
              tooltip: 'الشهر السابق',
              onPressed: _busy
                  ? null
                  : () => setState(() => _month = shiftMonth(_month, -1)),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Text(
                monthLabelAr(_month),
                key: const Key('collectMonth'),
                textAlign: TextAlign.center,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
            ),
            IconButton(
              key: const Key('nextMonth'),
              tooltip: 'الشهر التالي',
              onPressed: _busy
                  ? null
                  : () => setState(() => _month = shiftMonth(_month, 1)),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        if (remaining != null && remaining.piastres > 0) ...[
          const SizedBox(height: MdSpace.s1),
          _Remaining(remaining: remaining, typed: _typed),
        ],
        const SizedBox(height: MdSpace.s3),
        MdTextField(
          key: const Key('amountField'),
          label: 'المبلغ (جنيه)',
          controller: _amount,
          error: _error,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textDirection: TextDirection.ltr,
          enabled: !_busy,
          autofocus: true,
          suffix: remaining == null || remaining.piastres <= 0
              ? null
              : TextButton(
                  key: const Key('fillRemaining'),
                  onPressed: _busy
                      ? null
                      : () => setState(() => _amount.text = remaining.toWire()),
                  child: const Text('المتبقي كله'),
                ),
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: MdSpace.s4),
        Text(
          'طريقة الدفع',
          style: MdType.bodyS.copyWith(
            color: c.text,
            fontWeight: FontWeight.w500,
          ),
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
        const SizedBox(height: MdSpace.s5),
        MdButton(
          key: const Key('collectConfirm'),
          label: _typed == null ? 'تحصيل' : 'تحصيل ${egp(_typed!)}',
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    ),
  );
}

/// What is owed, and how much of it the typed amount covers, live.
class _Remaining extends StatelessWidget {
  const _Remaining({required this.remaining, required this.typed});

  final Money remaining;
  final Money? typed;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final pays = (typed?.piastres ?? 0).clamp(0, remaining.piastres);
    return MdCard(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 14, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'المتبقي ${egp(remaining)}',
            key: const Key('collectRemaining'),
            style: MdType.bodyStrong.copyWith(color: c.text),
          ),
          const SizedBox(height: 8),
          MdStackedBar(
            segments: [
              (value: pays, color: c.ok),
              (value: remaining.piastres - pays, color: c.cautionFill),
            ],
          ),
        ],
      ),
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
    final (icon, ink) = switch (method) {
      PaymentMethod.cash => (Icons.payments_outlined, c.money),
      PaymentMethod.instapay => (Icons.swap_horiz_rounded, c.exam),
      PaymentMethod.wallet => (Icons.phone_android_rounded, c.homework),
      _ => (Icons.more_horiz_rounded, c.info),
    };
    final radius = BorderRadius.circular(MdRadius.md);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: mdDuration(context, const Duration(milliseconds: 220)),
          height: 66,
          decoration: BoxDecoration(
            color: selected ? c.primarySoft : c.surface,
            borderRadius: radius,
            border: Border.all(
              color: selected ? c.primary : c.hairline,
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 21, color: ink),
              const SizedBox(height: 4),
              Text(
                paymentMethodAr(method),
                maxLines: 1,
                style: MdType.caption.copyWith(
                  color: c.text,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
  TeacherCopy? copy,
  LinkLauncher? launch,
}) async {
  // The receipt is a WhatsApp message: only with send_whatsapp. Read before the
  // awaits (`context.can` watches, which is only allowed while building).
  final claims = claimsOf(context.read<AuthCubit>().state);
  final canSend =
      claims != null && PermissionSet.fromClaims(claims).has(kSendWhatsapp);
  final done = await showCollectPaymentSheet(
    context,
    money: money,
    studentId: student.id,
    studentName: student.name,
    month: month,
    remaining: remaining,
  );
  if (done == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  assert(
    messenger != null,
    'runCollectFlow needs a ScaffoldMessenger above it to confirm the payment',
  );
  if (messenger == null) return;
  final title = copy;
  messenger.showSnackBar(
    SnackBar(
      content: Text('تم تسجيل ${egp(done.amount)}'),
      action: title == null || !canSend
          ? null
          : SnackBarAction(
              label: 'إرسال إيصال',
              onPressed: () async {
                // Known only from a REAL invoice that was read successfully.
                Money? left;
                try {
                  final v = await money.invoices(
                    studentId: student.id,
                    month: done.month,
                  );
                  if (v.isNotEmpty && !v.first.isPlaceholder) {
                    left = v.first.displayRemaining;
                  }
                } on Object {
                  // Without the balance the receipt still states what was paid.
                }
                final hasGuardian =
                    receiptUri(
                      student: student,
                      month: done.month,
                      amount: done.amount,
                      remaining: left,
                      copy: title,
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
                            ? 'معرفناش نفتح واتساب. اتأكد إنه متسطّب على الجهاز وجرّب تاني.'
                            : 'مفيش رقم ولي أمر صحيح للطالب ده. ضيفه من بيانات الطالب.',
                      ),
                    ),
                  );
                }
              },
            ),
    ),
  );
}
