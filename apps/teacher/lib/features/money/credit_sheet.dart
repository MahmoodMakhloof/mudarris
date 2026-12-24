import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/money_repository.dart';
import 'money_labels.dart';
import 'money_support.dart';

enum CreditMode { apply, refund }

/// Opens the credit sheet on the root navigator; true when a command was queued.
/// [apply] spends credit on [month]'s invoice; [refund] hands cash back.
/// [balance] is the student's credit as the phone shows it.
Future<bool> showCreditSheet(
  BuildContext context, {
  required MoneyAccess money,
  required CreditMode mode,
  required String studentId,
  required String studentName,
  required Money balance,
  String? month,
  Money? remaining,
  Money? suggested,
}) async {
  final done = await showMoneyDialog<bool>(
    context,
    (dialogContext) => CreditSheet(
      money: money,
      mode: mode,
      studentId: studentId,
      studentName: studentName,
      balance: balance,
      month: month,
      remaining: remaining,
      suggested: suggested,
    ),
  );
  return done == true;
}

/// The server spends credit by itself on what comes next (V-ADVANCE). Here it is
/// handed back, or put on a month it was taken off by hand. Both cap at
/// 1,000,000.00 per command; the server refuses more than the balance or, for
/// apply, more than the invoice's remaining (its Arabic message then shows on
/// the sync status page).
class CreditSheet extends StatefulWidget {
  const CreditSheet({
    super.key,
    required this.money,
    required this.mode,
    required this.studentId,
    required this.studentName,
    required this.balance,
    this.month,
    this.remaining,
    this.suggested,
  });

  final MoneyAccess money;
  final CreditMode mode;
  final String studentId;
  final String studentName;
  final Money balance;
  final String? month;
  final Money? remaining;
  final Money? suggested;

  @override
  State<CreditSheet> createState() => _CreditSheetState();
}

class _CreditSheetState extends State<CreditSheet> {
  late final _amount = TextEditingController(text: _initial());
  final _note = TextEditingController();
  String? _error;
  String? _noteError;
  bool _busy = false;

  String _initial() {
    final s = widget.suggested;
    if (s != null && s.piastres > 0) return plainAmount(s);
    final r = widget.remaining;
    if (widget.mode == CreditMode.apply && r != null && r.piastres > 0) {
      return plainAmount(
        r.piastres < widget.balance.piastres ? r : widget.balance,
      );
    }
    return widget.balance.piastres > 0 ? plainAmount(widget.balance) : '';
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    try {
      parseAmountInput(_amount.text);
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
      if (widget.mode == CreditMode.apply) {
        await widget.money.applyCredit(
          studentId: widget.studentId,
          month: widget.month!,
          amount: _amount.text,
        );
      } else {
        await widget.money.refundCredit(
          studentId: widget.studentId,
          amount: _amount.text,
          note: _note.text,
        );
      }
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
        _error = 'متحفظش. جرّب تاني.';
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final apply = widget.mode == CreditMode.apply;
    return MoneyDialogShell(
      title: apply ? 'ادفع من المدفوع مقدم' : 'رجّع الفلوس للطالب',
      content: [
        Text(
          widget.studentName,
          style: MdType.bodyStrong.copyWith(color: c.text),
        ),
        const SizedBox(height: MdSpace.s2),
        Text(
          'مدفوع مقدم ${egp(widget.balance)}',
          key: const Key('creditBalance'),
          style: MdType.body.copyWith(color: c.textMuted),
        ),
        if (apply && widget.month != null)
          Text(
            'على فاتورة ${monthLabelAr(widget.month!)}'
            '${widget.remaining == null ? '' : ' (المتبقي ${egp(widget.remaining!)})'}',
            style: MdType.caption.copyWith(color: c.textMuted),
          ),
        const SizedBox(height: MdSpace.s3),
        MdTextField(
          key: const Key('creditAmount'),
          label: 'المبلغ (جنيه)',
          controller: _amount,
          error: _error,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textDirection: TextDirection.ltr,
          enabled: !_busy,
          autofocus: true,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        if (!apply) ...[
          const SizedBox(height: MdSpace.s3),
          MdTextField(
            key: const Key('creditNote'),
            label: 'ملاحظة (اختياري)',
            controller: _note,
            error: _noteError,
            maxLines: 2,
            enabled: !_busy,
          ),
        ],
      ],
      actions: [
        MdButton(
          key: const Key('creditCancel'),
          label: 'إلغاء',
          kind: MdButtonKind.ghost,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
        MdButton(
          key: const Key('creditConfirm'),
          label: apply ? 'ادفع منه' : 'رجّعتها كاش',
          onPressed: _busy ? null : _submit,
        ),
      ],
    );
  }
}
