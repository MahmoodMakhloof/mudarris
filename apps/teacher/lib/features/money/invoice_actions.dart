import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/pick_sheets.dart';
import '../../data/repos/money_repository.dart';
import '../whatsapp/send_sheet.dart';
import '../whatsapp/templates_repository.dart';
import 'credit_sheet.dart';
import 'invoice_card.dart';
import 'money_labels.dart';
import 'money_support.dart';
import 'reopen_dialog.dart';

/// What teachers sell beside the month, offered as names of an extra.
const kUsualExtras = ['ملزمة', 'كتاب', 'مراجعة', 'حصة زيادة'];

/// Shown when a cancel was queued for an invoice that has collected money: the
/// server may refuse it, so it must not read as done.
const kCancelPaidQueuedToast =
    'اتبعت الطلب، وممكن السيرفر يرفضه لو الفاتورة عليها مدفوعات';

enum InvoiceAction { reopen, applyCredit, adjust, cancel, uncancel }

String invoiceActionLabel(InvoiceAction a) => switch (a) {
  InvoiceAction.reopen => 'إلغاء المدفوع',
  InvoiceAction.applyCredit => 'ادفع من المدفوع مقدم',
  InvoiceAction.adjust => 'خصم أو زيادة',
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
                  ? '${invoiceActionLabel(a)} (محتاج صلاحية عرض المدفوعات)'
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
      if (ok && context.mounted) _toast(context, 'اتلغى المدفوع');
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
      if (ok && context.mounted) _toast(context, 'اتدفعت من المدفوع مقدم');
    case InvoiceAction.adjust:
      final ok = await showAdjustInvoiceDialog(
        context,
        money: money,
        studentId: row.studentId,
        studentName: studentName,
        month: row.month,
        net: view.displayNet,
      );
      if (ok && context.mounted) _toast(context, 'اتسجّل التعديل');
    case InvoiceAction.cancel:
      final paid = view.displayCollected;
      final sure = await showMoneyConfirm(
        context,
        title: 'إلغاء الفاتورة؟',
        body: paid.piastres > 0
            ? 'مدفوع منها ${egp(paid)}، والفاتورة اللي عليها مدفوعات مش بتتلغي. '
                  'اختار «إلغاء المدفوع» الأول، وبعدها الغيها. '
                  'تبعت طلب الإلغاء برضه؟'
            : 'هتتلغي فاتورة ${monthLabelAr(row.month)} لـ $studentName.',
        confirmLabel: paid.piastres > 0 ? 'ابعت الطلب' : 'إلغاء الفاتورة',
        cancelLabel: 'رجوع',
        danger: true,
      );
      if (!sure || !context.mounted) return;
      try {
        await money.cancelInvoice(studentId: row.studentId, month: row.month);
        if (context.mounted) {
          _toast(
            context,
            paid.piastres > 0 ? kCancelPaidQueuedToast : 'الإلغاء اتسجّل',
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
        if (context.mounted) _toast(context, 'الاسترجاع اتسجّل');
      } on Object catch (e) {
        if (context.mounted) _toast(context, moneyErrorAr(e));
      }
  }
}

/// A manual adjustment: a discount with its reason, which stays with the staff, or an extra under a name the family reads.
/// With [net], the invoice as it is, it says what the invoice becomes.
Future<bool> showAdjustInvoiceDialog(
  BuildContext context, {
  required MoneyAccess money,
  required String studentId,
  required String studentName,
  required String month,
  Money? net,
}) async {
  final done = await showMoneyDialog<bool>(
    context,
    (dialogContext) => AdjustInvoiceDialog(
      money: money,
      studentId: studentId,
      studentName: studentName,
      month: month,
      net: net,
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
    this.net,
  });

  final MoneyAccess money;
  final String studentId;
  final String studentName;
  final String month;
  final Money? net;

  @override
  State<AdjustInvoiceDialog> createState() => _AdjustInvoiceDialogState();
}

class _AdjustInvoiceDialogState extends State<AdjustInvoiceDialog> {
  final _delta = TextEditingController();
  final _reason = TextEditingController();
  final _errors = <String, String>{};
  bool _busy = false;

  /// On the invoice, not off it.
  bool _more = false;

  static const _whyLess = ['خصم خاص', 'غاب كتير', 'اتفاق مع ولي الأمر'];

  @override
  void dispose() {
    _delta.dispose();
    _reason.dispose();
    super.dispose();
  }

  /// The amount with its sign. A sign that was typed wins: some keyboards have one, and some teachers use it.
  String get _signed {
    final t = _delta.text.trim();
    return t.isEmpty || _more || '+-\u2212\u2013\u2012'.contains(t[0])
        ? t
        : '-$t';
  }

  /// On the invoice, whichever way it was said.
  bool get _isExtra {
    final t = _signed;
    return t.isEmpty ? _more : !'-\u2212\u2013\u2012'.contains(t[0]);
  }

  /// What the invoice becomes; null while the amount cannot be read.
  Money? get _after {
    final net = widget.net;
    if (net == null) return null;
    try {
      return Money(net.piastres + parseDeltaInput(_signed).piastres);
    } on CollectInputError {
      return null;
    }
  }

  void _pick({required bool more}) => setState(() {
    _more = more;
    _errors.clear();
    // The other side's usual reasons do not fit this one.
    final others = more ? _whyLess : kUsualExtras;
    if (others.contains(_reason.text)) _reason.clear();
  });

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errors.clear();
    });
    try {
      if (_isExtra) {
        await widget.money.addExtra(
          studentIds: [widget.studentId],
          month: widget.month,
          title: _reason.text,
          amount: _signed.replaceFirst('+', ''),
        );
      } else {
        await widget.money.adjustInvoice(
          studentId: widget.studentId,
          month: widget.month,
          delta: _signed,
          reason: _reason.text,
        );
      }
    } on CollectInputError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errors[switch (e.field) {
              'title' => 'reason',
              'amount' || 'month' => 'delta',
              final f => f,
            }] =
            e.message;
      });
      return;
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errors['delta'] = 'متحفظش. جرّب تاني.';
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final after = _after;
    return MoneyDialogShell(
      title: 'خصم أو زيادة',
      content: [
        Text(
          '${widget.studentName} - ${monthLabelAr(widget.month)}',
          style: MdType.bodyStrong.copyWith(color: c.text),
        ),
        const SizedBox(height: MdSpace.s3),
        Row(
          spacing: MdSpace.s2,
          children: [
            for (final (more, label) in const [(false, 'خصم'), (true, 'زيادة')])
              Expanded(
                child: PickCell(
                  key: Key(more ? 'adjustMore' : 'adjustLess'),
                  label: label,
                  section: MdSection.money,
                  selected: _more == more,
                  onTap: _busy ? null : () => _pick(more: more),
                ),
              ),
          ],
        ),
        const SizedBox(height: MdSpace.s3),
        MdTextField(
          key: const Key('adjustDelta'),
          label: 'المبلغ (جنيه)',
          controller: _delta,
          error: _errors['delta'],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textDirection: TextDirection.ltr,
          enabled: !_busy,
          autofocus: true,
          onChanged: (_) => setState(_errors.clear),
        ),
        if (after != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
            child: Text(
              after.isNegative
                  ? 'الخصم أكبر من الفاتورة (${egp(widget.net!)})'
                  : 'الفاتورة هتبقى ${egp(after)} بدل ${egp(widget.net!)}',
              key: const Key('adjustAfter'),
              style: MdType.bodyStrong.copyWith(
                color: after.isNegative ? c.warn : c.text,
              ),
            ),
          ),
        const SizedBox(height: MdSpace.s3),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final why in _more ? kUsualExtras : _whyLess)
              MdChip(
                key: Key('adjustWhy:$why'),
                label: why,
                selected: _reason.text == why,
                onTap: _busy
                    ? null
                    : () => setState(() {
                        _reason.text = why;
                        _errors.remove('reason');
                      }),
              ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        MdTextField(
          key: const Key('adjustReason'),
          label: _more ? 'هو إيه؟ (ولي الأمر هيقراها)' : 'السبب (ليك إنت بس)',
          controller: _reason,
          error: _errors['reason'],
          enabled: !_busy,
          onChanged: (_) => setState(() => _errors.remove('reason')),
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
          label: 'حفظ',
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
              tooltip: 'الشهر اللي قبله',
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
              tooltip: 'الشهر اللي بعده',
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
                amount: view.displayNet,
                remaining: view.displayRemaining,
                extras: view.extras,
              ),
            )
          : null,
      onRemoveExtra:
          context.can(kEditInvoices) &&
              view.row.status != InvoiceStatus.cancelled
          ? (x) => _removeExtra(context, x)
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

  Future<void> _removeExtra(BuildContext context, InvoiceExtra x) async {
    // More was paid than the rest of the month: it is the student's.
    final over = view.displayCollected - (view.displayNet - x.amount);
    final sure = await showMoneyConfirm(
      context,
      title: 'تشيل ${x.title}؟',
      body: [
        '${egp(x.amount)} هيتشال من حساب $studentName عن '
            '${monthLabelAr(view.row.month)}.',
        if (over.piastres > 0)
          'واللي اتدفع زيادة (${egp(over)}) هيتخصم لوحده من أول شهر عليه.',
      ].join(' '),
      confirmLabel: 'شيله',
      cancelLabel: 'رجوع',
      danger: true,
    );
    if (!sure || !context.mounted) return;
    try {
      await money.removeExtra(x.id);
    } on Object catch (e) {
      if (context.mounted) _toast(context, moneyErrorAr(e));
    }
  }
}

/// Feeds the students' credit balances (`view_payments`) to [builder]; without
/// that permission nothing is read and the map is empty (fail closed).
class CreditsBuilder extends StatefulWidget {
  const CreditsBuilder({super.key, required this.money, required this.builder});

  final MoneyAccess money;
  final Widget Function(BuildContext context, Map<String, Money> credits)
  builder;

  @override
  State<CreditsBuilder> createState() => _CreditsBuilderState();
}

class _CreditsBuilderState extends State<CreditsBuilder> {
  Stream<Map<String, Money>>? _credits;

  @override
  Widget build(BuildContext context) {
    _credits = context.can(kViewPayments)
        ? _credits ?? widget.money.watchCredits()
        : null;
    // The same tree with and without the permission: it can change while the page is open, and what [builder] listens to
    // would start over.
    return StreamBuilder<Map<String, Money>>(
      stream: _credits,
      builder: (context, snap) => widget.builder(
        context,
        _credits == null ? const {} : snap.data ?? const {},
      ),
    );
  }
}
