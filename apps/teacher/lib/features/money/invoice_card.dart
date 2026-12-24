import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/money_repository.dart';
import 'money_labels.dart';

/// One invoice: student, month, status, what was collected (with the device's own
/// unconfirmed payments added) and what is left. [onCollect] is null when the user
/// may not collect (fail closed).
class InvoiceCard extends StatelessWidget {
  const InvoiceCard({
    super.key,
    required this.view,
    required this.studentName,
    this.onCollect,
    this.showStudent = true,
    this.menu,
    this.onRemind,
    this.onRemoveExtra,
  });

  final InvoiceView view;
  final String studentName;
  final bool showStudent;
  final VoidCallback? onCollect;

  /// The actions menu (reopen, cancel, ...); null when the user has none.
  final Widget? menu;

  /// Opens the WhatsApp reminder; null without `send_whatsapp` or nothing owed.
  final VoidCallback? onRemind;

  /// Takes a named amount off again; null when the user may not.
  final void Function(InvoiceExtra extra)? onRemoveExtra;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final row = view.row;
    final status = view.displayStatus;
    final muted = MdType.bodyS.copyWith(color: c.textMuted);
    final owes = view.displayRemaining.piastres > 0;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  showStudent ? studentName : monthLabelAr(row.month),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MdType.titleM.copyWith(color: c.text, height: 1.25),
                ),
              ),
              ?menu,
            ],
          ),
          // The month and the pills share a line; in large text the pills take
          // the next one.
          Wrap(
            alignment: showStudent
                ? WrapAlignment.spaceBetween
                : WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s1,
            children: [
              if (showStudent) Text(monthLabelAr(row.month), style: muted),
              Wrap(
                spacing: MdSpace.s1,
                runSpacing: MdSpace.s1,
                children: [
                  // «Late» says «unpaid» too; a part paid is worth saying
                  // beside it.
                  if (view.overdue)
                    const MdPill(label: 'متأخر', tone: MdPillTone.warn),
                  if (!view.overdue || status != InvoiceStatus.pending)
                    MdPill(
                      label: view.isPlaceholder
                          ? 'الفاتورة لسه بتتحسب'
                          : invoiceStatusAr(status),
                      tone: invoiceStatusTone(status),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          Row(
            spacing: MdSpace.s2,
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    'المتبقي ${egp(view.displayRemaining)}',
                    key: const Key('displayRemaining'),
                    style: owes ? MdType.titleL.copyWith(color: c.text) : muted,
                  ),
                ),
              ),
              if (onRemind != null)
                IconButton(
                  key: Key('remind:${row.id}'),
                  tooltip: 'تذكير واتساب',
                  icon: const Icon(Icons.chat_outlined),
                  color: c.primaryText,
                  onPressed: onRemind,
                ),
              if (onCollect != null)
                MdButton(
                  key: Key('collect:${row.id}'),
                  label: 'تحصيل',
                  // Paid in full: collecting is still possible (in advance),
                  // but it is not what the card asks for.
                  kind: owes ? MdButtonKind.primary : MdButtonKind.ghost,
                  dense: true,
                  onPressed: onCollect,
                ),
            ],
          ),
          const SizedBox(height: 10),
          MdStackedBar(
            height: 8,
            segments: [
              (value: view.displayCollected.piastres, color: c.ok),
              (
                value: view.displayRemaining.piastres,
                color: view.displayCollected.piastres > 0
                    ? c.cautionFill
                    : c.warnFill,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _Amount(
                Text(
                  'المحصّل ${egp(view.displayCollected)}',
                  key: const Key('displayCollected'),
                  style: muted,
                ),
              ),
              _Amount(
                Text(
                  'الصافي ${egp(view.displayNet)}',
                  key: const Key('displayNet'),
                  style: muted,
                ),
                end: true,
              ),
            ],
          ),
          if (view.extras.isNotEmpty) ...[
            const SizedBox(height: MdSpace.s2),
            Text('منه:', style: muted),
            for (final x in view.extras)
              _Extra(
                x,
                onRemove: onRemoveExtra == null
                    ? null
                    : () => onRemoveExtra!(x),
              ),
          ],
          if (view.hasPending) ...[
            const SizedBox(height: MdSpace.s2),
            Row(
              children: [
                const MdPill(
                  label: kPendingPaymentLabel,
                  tone: MdPillTone.soft,
                ),
                const SizedBox(width: MdSpace.s2),
                Expanded(
                  child: Text(
                    'منها ${egp(view.pendingCollected)} لسه ماوصلتش السيرفر',
                    key: const Key('pendingNote'),
                    style: muted,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A booklet or a book on the month: its name, how much, and the way to take it off.
class _Extra extends StatelessWidget {
  const _Extra(this.extra, {required this.onRemove});

  final InvoiceExtra extra;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final style = MdType.body.copyWith(color: c.text);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: onRemove == null ? 30 : 44),
      child: Row(
        key: Key('extra:${extra.id}'),
        children: [
          Expanded(
            child: Text(
              extra.pending
                  ? '${extra.title} ($kPendingPaymentLabel)'
                  : extra.title,
              style: style,
            ),
          ),
          const SizedBox(width: MdSpace.s2),
          Text(
            egp(extra.amount),
            style: MdType.bodyStrong.copyWith(color: c.text),
          ),
          if (onRemove != null)
            IconButton(
              key: Key('removeExtra:${extra.id}'),
              tooltip: 'شيل ${extra.title}',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close_rounded, size: 20, color: c.textMuted),
              onPressed: onRemove,
            ),
        ],
      ),
    );
  }
}

/// Half of the row: a long amount shrinks a little instead of breaking
/// between the number and the currency.
class _Amount extends StatelessWidget {
  const _Amount(this.text, {this.end = false});

  final Text text;
  final bool end;

  @override
  Widget build(BuildContext context) => Expanded(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: end
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: text,
    ),
  );
}
