import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/money_repository.dart';
import '../whatsapp/send_sheet.dart';
import '../whatsapp/templates_repository.dart';
import 'credit_sheet.dart';
import 'invoice_card.dart';
import 'money_labels.dart';
import 'money_support.dart';
import 'reopen_dialog.dart';

/// Shown when a cancel was queued for an invoice that has collected money: the
/// server may refuse it, so it must not read as done.
const kCancelPaidQueuedToast =
    'اتبعت الطلب، وممكن السيرفر يرفضه لو الفاتورة عليها مدفوعات';

enum InvoiceAction { reopen, applyCredit, adjust, cancel, uncancel }

String invoiceActionLabel(InvoiceAction a) => switch (a) {
  InvoiceAction.reopen => 'إعادة فتح الفاتورة',
  InvoiceAction.applyCredit => 'استخدام الرصيد',
  InvoiceAction.adjust => 'تعديل المبلغ',
  InvoiceAction.cancel => 'إلغاء الفاتورة',
  InvoiceAction.uncancel => 'استرجاع الفاتورة',
};

/// The actions the user may run on [view]. Every one needs `edit_invoices`
/// ([canEdit]); a placeholder (no invoice yet) offers none. Reopen is listed
/// whenever something is collected but is disabled by the caller without
/// `view_payments` (see [InvoiceActionsMenu]).
List<InvoiceAction> invoiceActionsFor(
  InvoiceView view, {
  required bool canEdit,
  Money credit = Money.zero,
}) {
  if (!canEdit || view.isPlaceholder) return const [];
  final cancelled = view.row.status == InvoiceStatus.cancelled;
  return [
    if (cancelled) InvoiceAction.uncancel,
    if (!cancelled && view.displayCollected.piastres > 0) InvoiceAction.reopen,
    if (!cancelled && credit.piastres > 0 && view.displayRemaining.piastres > 0)
      InvoiceAction.applyCredit,
    if (!cancelled) InvoiceAction.adjust,
    if (!cancelled) InvoiceAction.cancel,
  ];
}

/// The "more" menu of an invoice card.
class InvoiceActionsMenu extends StatelessWidget {
  const InvoiceActionsMenu({
    super.key,
    required this.view,
    required this.actions,
    required this.canViewPayments,
    required this.onSelected,
  });

  final InvoiceView view;
  final List<InvoiceAction> actions;
  final bool canViewPayments;
  final void Function(InvoiceAction action) onSelected;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<InvoiceAction>(
      key: Key('actions:${view.row.id}'),
      tooltip: 'إجراءات',
      icon: Icon(Icons.more_vert, color: MdColors.of(context).textMuted),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final a in actions)
          PopupMenuItem<InvoiceAction>(
            key: Key('action:${a.name}'),
            value: a,
            // Fail closed: no view_payments means no list of seen payments.
            enabled: a != InvoiceAction.reopen || canViewPayments,
            child: Text(
              a == InvoiceAction.reopen && !canViewPayments
                  ? '${invoiceActionLabel(a)} (تحتاج عرض المدفوعات)'
                  : invoiceActionLabel(a),
            ),
          ),
      ],
    );
  }
}

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(text)));
}

/// Runs [action] on [view]: each opens its own dialog on the root navigator.
Future<void> runInvoiceAction(
  BuildContext context, {
  required InvoiceAction action,
  required MoneyAccess money,
  required InvoiceView view,
  required String studentName,
  required bool canViewPayments,
  Money credit = Money.zero,
}) async {
  final row = view.row;
  switch (action) {
    case InvoiceAction.reopen:
      final ok = await showReopenDialog(
        context,
        money: money,
        invoiceId: row.id,
        studentName: studentName,
        month: row.month,
        canViewPayments: canViewPayments,
      );
      if (ok && context.mounted) _toast(context, 'تم تسجيل إعادة الفتح');
    case InvoiceAction.applyCredit:
      final ok = await showCreditSheet(
        context,
        money: money,
        mode: CreditMode.apply,
        studentId: row.studentId,
        studentName: studentName,
        balance: credit,
        month: row.month,
        remaining: view.displayRemaining,
      );
      if (ok && context.mounted) _toast(context, 'تم تسجيل استخدام الرصيد');
    case InvoiceAction.adjust:
      final ok = await showAdjustInvoiceDialog(
        context,
        money: money,
        studentId: row.studentId,
        studentName: studentName,
        month: row.month,
      );
      if (ok && context.mounted) _toast(context, 'تم تسجيل التعديل');
    case InvoiceAction.cancel:
      final paid = view.displayCollected;
      final sure = await showMoneyConfirm(
        context,
        title: 'إلغاء الفاتورة؟',
        body: paid.piastres > 0
            ? 'على الفاتورة دي مدفوعات ${egp(paid)}. السيرفر بيرفض إلغاء فاتورة '
                  'عليها مدفوعات، فأعد فتحها الأول لو عايز تلغيها. '
                  'تبعت طلب الإلغاء برضه؟'
            : 'هتتلغي فاتورة ${monthLabelAr(row.month)} لـ $studentName.',
        confirmLabel: paid.piastres > 0 ? 'أرسل الطلب' : 'إلغاء الفاتورة',
        danger: true,
      );
      if (!sure || !context.mounted) return;
      try {
        await money.cancelInvoice(studentId: row.studentId, month: row.month);
        if (context.mounted) {
          _toast(
            context,
            paid.piastres > 0 ? kCancelPaidQueuedToast : 'تم تسجيل الإلغاء',
          );
        }
      } on Object catch (e) {
        if (context.mounted) _toast(context, moneyErrorAr(e));
      }
    case InvoiceAction.uncancel:
      final sure = await showMoneyConfirm(
        context,
        title: 'استرجاع الفاتورة؟',
        body: 'هترجع فاتورة ${monthLabelAr(row.month)} لـ $studentName.',
        confirmLabel: 'استرجاع',
      );
      if (!sure || !context.mounted) return;
      try {
        await money.uncancelInvoice(studentId: row.studentId, month: row.month);
        if (context.mounted) _toast(context, 'تم تسجيل الاسترجاع');
      } on Object catch (e) {
        if (context.mounted) _toast(context, moneyErrorAr(e));
      }
  }
}

/// A manual adjustment: a signed amount (minus lowers the invoice) and a reason.
Future<bool> showAdjustInvoiceDialog(
  BuildContext context, {
  required MoneyAccess money,
  required String studentId,
  required String studentName,
  required String month,
}) async {
  final done = await showMoneyDialog<bool>(
    context,
    (dialogContext) => AdjustInvoiceDialog(
      money: money,
      studentId: studentId,
      studentName: studentName,
      month: month,
    ),
  );
  return done == true;
}

class AdjustInvoiceDialog extends StatefulWidget {
  const AdjustInvoiceDialog({
    super.key,
    required this.money,
    required this.studentId,
    required this.studentName,
    required this.month,
  });

  final MoneyAccess money;
  final String studentId;
  final String studentName;
  final String month;

  @override
  State<AdjustInvoiceDialog> createState() => _AdjustInvoiceDialogState();
}

class _AdjustInvoiceDialogState extends State<AdjustInvoiceDialog> {
  final _delta = TextEditingController();
  final _reason = TextEditingController();
  final _errors = <String, String>{};
  bool _busy = false;

  @override
  void dispose() {
    _delta.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errors.clear();
    });
    try {
      await widget.money.adjustInvoice(
        studentId: widget.studentId,
        month: widget.month,
        delta: _delta.text,
        reason: _reason.text,
      );
    } on CollectInputError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errors[e.field] = e.message;
      });
      return;
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errors['delta'] = 'تعذّر الحفظ. حاول مرة أخرى.';
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MoneyDialogShell(
      title: 'تعديل مبلغ الفاتورة',
      content: [
        Text(
          '${widget.studentName} - ${monthLabelAr(widget.month)}',
          style: MdType.bodyStrong.copyWith(color: c.text),
        ),
        const SizedBox(height: MdSpace.s2),
        Text(
          'اكتب المبلغ بالسالب للخصم (-25) أو بالموجب للزيادة (+25).',
          style: MdType.caption.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: MdSpace.s3),
        MdTextField(
          key: const Key('adjustDelta'),
          label: 'المبلغ (جنيه)',
          controller: _delta,
          error: _errors['delta'],
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          textDirection: TextDirection.ltr,
          enabled: !_busy,
          autofocus: true,
          onChanged: (_) {
            if (_errors.isNotEmpty) setState(_errors.clear);
          },
        ),
        const SizedBox(height: MdSpace.s3),
        MdTextField(
          key: const Key('adjustReason'),
          label: 'السبب',
          controller: _reason,
          error: _errors['reason'],
          maxLines: 2,
          enabled: !_busy,
        ),
      ],
      actions: [
        MdButton(
          key: const Key('adjustCancel'),
          label: 'إلغاء',
          kind: MdButtonKind.ghost,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
        MdButton(
          key: const Key('adjustConfirm'),
          label: 'تعديل',
          onPressed: _busy ? null : _submit,
        ),
      ],
    );
  }
}

/// Creates the invoice of a month the student has none for (the server prices
/// it, or says it is not billable).
Future<bool> showCreateInvoiceDialog(
  BuildContext context, {
  required MoneyAccess money,
  required String studentId,
  required String studentName,
  required String month,
}) async {
  final done = await showMoneyDialog<bool>(
    context,
    (dialogContext) => CreateInvoiceDialog(
      money: money,
      studentId: studentId,
      studentName: studentName,
      month: month,
    ),
  );
  return done == true;
}

class CreateInvoiceDialog extends StatefulWidget {
  const CreateInvoiceDialog({
    super.key,
    required this.money,
    required this.studentId,
    required this.studentName,
    required this.month,
  });

  final MoneyAccess money;
  final String studentId;
  final String studentName;
  final String month;

  @override
  State<CreateInvoiceDialog> createState() => _CreateInvoiceDialogState();
}

class _CreateInvoiceDialogState extends State<CreateInvoiceDialog> {
  late String _month = widget.month;
  String? _error;
  bool _busy = false;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.money.createInvoice(
        studentId: widget.studentId,
        month: _month,
      );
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
    return MoneyDialogShell(
      title: 'إنشاء فاتورة',
      content: [
        Text(
          widget.studentName,
          style: MdType.bodyStrong.copyWith(color: c.text),
        ),
        Row(
          children: [
            IconButton(
              key: const Key('createPrevMonth'),
              tooltip: 'الشهر السابق',
              onPressed: _busy
                  ? null
                  : () => setState(() => _month = shiftMonth(_month, -1)),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Text(
                monthLabelAr(_month),
                key: const Key('createMonth'),
                textAlign: TextAlign.center,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
            ),
            IconButton(
              key: const Key('createNextMonth'),
              tooltip: 'الشهر التالي',
              onPressed: _busy
                  ? null
                  : () => setState(() => _month = shiftMonth(_month, 1)),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        if (_error != null)
          Text(
            _error!,
            key: const Key('createError'),
            style: MdType.bodyS.copyWith(color: c.warn),
          ),
      ],
      actions: [
        MdButton(
          key: const Key('createCancel'),
          label: 'إلغاء',
          kind: MdButtonKind.ghost,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
        MdButton(
          key: const Key('createConfirm'),
          label: 'إنشاء',
          onPressed: _busy ? null : _submit,
        ),
      ],
    );
  }
}

/// An [InvoiceCard] with its actions menu: reopen, credit, adjust, cancel,
/// uncancel, each gated by `edit_invoices` (reopen also by `view_payments`).
class ActionableInvoiceCard extends StatelessWidget {
  const ActionableInvoiceCard({
    super.key,
    required this.money,
    required this.view,
    required this.studentName,
    this.showStudent = true,
    this.onCollect,
    this.credits = const {},
  });

  final MoneyAccess money;
  final InvoiceView view;
  final String studentName;
  final bool showStudent;
  final VoidCallback? onCollect;

  /// Credit balance per student id.
  final Map<String, Money> credits;

  @override
  Widget build(BuildContext context) {
    final canPay = context.can(kViewPayments);
    final credit = canPay
        ? credits[view.row.studentId] ?? Money.zero
        : Money.zero;
    final actions = invoiceActionsFor(
      view,
      canEdit: context.can(kEditInvoices),
      credit: credit,
    );
    return InvoiceCard(
      view: view,
      studentName: studentName,
      showStudent: showStudent,
      onCollect: onCollect,
      onRemind:
          context.can(kSendWhatsapp) &&
              !view.isPlaceholder &&
              view.row.status != InvoiceStatus.cancelled &&
              view.displayRemaining.piastres > 0
          ? () => showSendSheet(
              context,
              canSend: true,
              studentId: view.row.studentId,
              send: SendContext(
                kind: TemplateKind.paymentReminder,
                month: view.row.month,
                amount: view.row.net,
                remaining: view.displayRemaining,
              ),
            )
          : null,
      menu: InvoiceActionsMenu(
        view: view,
        actions: actions,
        canViewPayments: canPay,
        onSelected: (a) => runInvoiceAction(
          context,
          action: a,
          money: money,
          view: view,
          studentName: studentName,
          canViewPayments: canPay,
          credit: credit,
        ),
      ),
    );
  }
}

/// Feeds the students' credit balances (`view_payments`) to [builder]; without
/// that permission nothing is read and the map is empty (fail closed).
class CreditsBuilder extends StatelessWidget {
  const CreditsBuilder({super.key, required this.money, required this.builder});

  final MoneyAccess money;
  final Widget Function(BuildContext context, Map<String, Money> credits)
  builder;

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewPayments)) return builder(context, const {});
    return StreamBuilder<Map<String, Money>>(
      stream: money.watchCredits(),
      builder: (context, snap) => builder(context, snap.data ?? const {}),
    );
  }
}
