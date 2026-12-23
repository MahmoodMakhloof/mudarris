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

/// Opens the collect dialog over the ROOT navigator and resolves to what was
/// collected, or null when cancelled. The dialog pops with its own builder
/// context, so it is safe inside a shell branch.
Future<CollectedPayment?> showCollectPaymentSheet(
  BuildContext context, {
  required MoneyAccess money,
  required String studentId,
  required String studentName,
  required String month,
  Money? remaining,
}) => showDialog<CollectedPayment>(
  context: context,
  barrierColor: MdColors.of(context).scrim,
  builder: (dialogContext) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.all(MdSpace.s4),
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
    // The dialog's own context: this widget sits inside the dialog route.
    Navigator.of(
      context,
    ).pop(CollectedPayment(amount: amount, month: _month, method: _method));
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
      child: Material(
        color: c.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MdRadius.xl),
          side: BorderSide(color: c.hairline),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('تحصيل دفعة', style: MdType.titleL.copyWith(color: c.text)),
              const SizedBox(height: MdSpace.s2),
              Text(
                widget.studentName,
                key: const Key('collectStudent'),
                style: MdType.body.copyWith(color: c.textMuted),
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
                    icon: const Icon(Icons.chevron_right),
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
                    icon: const Icon(Icons.chevron_left),
                  ),
                ],
              ),
              if (remaining != null && remaining.piastres > 0) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'المتبقي ${egp(remaining)}',
                        key: const Key('collectRemaining'),
                        style: MdType.caption.copyWith(color: c.textMuted),
                      ),
                    ),
                    TextButton(
                      key: const Key('fillRemaining'),
                      onPressed: _busy
                          ? null
                          : () => setState(
                              () => _amount.text = remaining.toWire(),
                            ),
                      child: const Text('المتبقي كله'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: MdSpace.s2),
              MdTextField(
                key: const Key('amountField'),
                label: 'المبلغ (جنيه)',
                controller: _amount,
                error: _error,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textDirection: TextDirection.ltr,
                enabled: !_busy,
                autofocus: true,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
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
              Wrap(
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: [
                  for (final m in kCollectMethods)
                    InkWell(
                      key: Key('method:${m.wire}'),
                      borderRadius: BorderRadius.circular(MdRadius.pill),
                      onTap: _busy ? null : () => setState(() => _method = m),
                      child: MdPill(
                        label: paymentMethodAr(m),
                        tone: _method == m
                            ? MdPillTone.caution
                            : MdPillTone.neutral,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: MdSpace.s4),
              MdTextField(
                key: const Key('noteField'),
                label: 'ملاحظة (اختياري)',
                controller: _note,
                error: _noteError,
                maxLines: 2,
                enabled: !_busy,
              ),
              const SizedBox(height: MdSpace.s6),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: [
                  MdButton(
                    key: const Key('collectCancel'),
                    label: 'إلغاء',
                    kind: MdButtonKind.ghost,
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  ),
                  MdButton(
                    key: const Key('collectConfirm'),
                    label: 'تحصيل',
                    onPressed: _busy ? null : _submit,
                  ),
                ],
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
