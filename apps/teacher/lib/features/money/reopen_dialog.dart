import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/money_repository.dart';
import 'money_labels.dart';
import 'money_support.dart';

/// Said when the user may not see payments: a reopen needs the list of payments
/// the device shows (the server voids whatever is not listed).
const kReopenNeedsPayments =
    'إعادة الفتح محتاجة صلاحية «عرض المدفوعات» عشان تتسجل المدفوعات اللي ظاهرة قدامك.';

/// Opens the reopen dialog on the root navigator; resolves true when the reopen
/// was queued. [canViewPayments] is read by the caller (fail closed: false means
/// the action is disabled and nothing is built or sent).
Future<bool> showReopenDialog(
  BuildContext context, {
  required MoneyAccess money,
  required String invoiceId,
  required String studentName,
  required String month,
  required bool canViewPayments,
}) async {
  final done = await showMoneyDialog<bool>(
    context,
    (dialogContext) => ReopenDialog(
      money: money,
      invoiceId: invoiceId,
      studentName: studentName,
      month: month,
      canViewPayments: canViewPayments,
    ),
  );
  return done == true;
}

/// Reopening an invoice voids the payments recorded before it. The server is told
/// exactly which payments (and credit) this phone shows, the phone's own unsent
/// ones included; anything else it voids becomes a conflict for the teacher.
class ReopenDialog extends StatefulWidget {
  const ReopenDialog({
    super.key,
    required this.money,
    required this.invoiceId,
    required this.studentName,
    required this.month,
    required this.canViewPayments,
  });

  final MoneyAccess money;
  final String invoiceId;
  final String studentName;
  final String month;
  final bool canViewPayments;

  @override
  State<ReopenDialog> createState() => _ReopenDialogState();
}

class _ReopenDialogState extends State<ReopenDialog> {
  final _reason = TextEditingController();
  ReopenSeen? _seen;
  String? _blocked;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!widget.canViewPayments) {
      _blocked = kReopenNeedsPayments;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await widget.money.reopenSeen(widget.invoiceId);
      if (mounted) setState(() => _seen = s);
    } on ReopenUnavailable catch (e) {
      if (mounted) setState(() => _blocked = e.message);
    } on Object catch (e) {
      if (mounted) setState(() => _blocked = moneyErrorAr(e));
    }
  }

  Future<void> _submit() async {
    if (_busy || _seen == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.money.reopen(widget.invoiceId, reason: _reason.text);
    } on ReopenUnavailable catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _blocked = e.message;
      });
      return;
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = moneyErrorAr(e);
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final seen = _seen;
    return MoneyDialogShell(
      title: 'إعادة فتح الفاتورة',
      content: [
        Text(
          '${widget.studentName} - ${monthLabelAr(widget.month)}',
          style: MdType.bodyStrong.copyWith(color: c.text),
        ),
        const SizedBox(height: MdSpace.s2),
        if (_blocked != null)
          Text(
            _blocked!,
            key: const Key('reopenBlocked'),
            style: MdType.body.copyWith(color: c.warn),
          )
        else if (seen == null)
          const Center(child: CircularProgressIndicator())
        else ...[
          Text(
            'هتتلغي المدفوعات المسجلة على الفاتورة دي (${egp(seen.collected)}) '
            'ويرجع المتبقي كامل، وتقدر تسجل التحصيل من جديد.',
            key: const Key('reopenSummary'),
            style: MdType.body.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s2),
          Text(
            'عدد المدفوعات المعروضة: ${seen.eventIds.length}',
            key: const Key('reopenCount'),
            style: MdType.caption.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s3),
          MdTextField(
            key: const Key('reopenReason'),
            label: 'السبب (اختياري)',
            controller: _reason,
            maxLines: 2,
            enabled: !_busy,
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: MdSpace.s2),
          Text(
            _error!,
            key: const Key('reopenError'),
            style: MdType.bodyS.copyWith(color: c.warn),
          ),
        ],
      ],
      actions: [
        MdButton(
          key: const Key('reopenCancel'),
          label: 'إلغاء',
          kind: MdButtonKind.ghost,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
        MdButton(
          key: const Key('reopenConfirm'),
          label: 'إعادة الفتح',
          kind: MdButtonKind.danger,
          onPressed: _busy || _blocked != null || seen == null ? null : _submit,
        ),
      ],
    );
  }
}
