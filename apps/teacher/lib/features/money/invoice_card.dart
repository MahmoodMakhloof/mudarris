import 'package:flutter/material.dart';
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
  });

  final InvoiceView view;
  final String studentName;
  final bool showStudent;
  final VoidCallback? onCollect;

  /// The actions menu (reopen, cancel, ...); null when the user has none.
  final Widget? menu;

  /// Opens the WhatsApp reminder; null without `send_whatsapp` or nothing owed.
  final VoidCallback? onRemind;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final row = view.row;
    final muted = MdType.caption.copyWith(color: c.textMuted);
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  showStudent ? studentName : monthLabelAr(row.month),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
              if (view.overdue) ...[
                const MdPill(label: 'متأخر', tone: MdPillTone.warn),
                const SizedBox(width: MdSpace.s2),
              ],
              MdPill(
                label: view.isPlaceholder
                    ? 'بانتظار الفاتورة'
                    : invoiceStatusAr(row.status),
                tone: invoiceStatusTone(row.status),
              ),
              ?menu,
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          if (showStudent) Text(monthLabelAr(row.month), style: muted),
          const SizedBox(height: MdSpace.s2),
          Row(
            children: [
              _Amount(Text('الصافي ${egp(row.net)}', style: muted)),
              _Amount(
                Text(
                  'المحصّل ${egp(view.displayCollected)}',
                  key: const Key('displayCollected'),
                  style: muted,
                ),
              ),
              _Amount(
                Text(
                  'المتبقي ${egp(view.displayRemaining)}',
                  key: const Key('displayRemaining'),
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
            ],
          ),
          if (view.hasPending) ...[
            const SizedBox(height: MdSpace.s2),
            Row(
              children: [
                const MdPill(
                  label: kPendingPaymentLabel,
                  tone: MdPillTone.goldOutline,
                ),
                const SizedBox(width: MdSpace.s2),
                Expanded(
                  child: Text(
                    'منها ${egp(view.pendingCollected)} لم تصل للخادم بعد',
                    key: const Key('pendingNote'),
                    style: muted,
                  ),
                ),
              ],
            ),
          ],
          if (onCollect != null || onRemind != null) ...[
            const SizedBox(height: MdSpace.s3),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: [
                  if (onRemind != null)
                    MdButton(
                      key: Key('remind:${row.id}'),
                      label: 'تذكير واتساب',
                      icon: Icons.chat_outlined,
                      kind: MdButtonKind.ghost,
                      onPressed: onRemind,
                    ),
                  if (onCollect != null)
                    MdButton(
                      key: Key('collect:${row.id}'),
                      label: 'تحصيل',
                      // Paid in full: collecting is still possible (in advance),
                      // but it is not what the card asks for.
                      kind: view.displayRemaining.piastres > 0
                          ? MdButtonKind.secondary
                          : MdButtonKind.ghost,
                      onPressed: onCollect,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A third of the row: a long amount shrinks a little instead of breaking
/// between the number and the currency.
class _Amount extends StatelessWidget {
  const _Amount(this.text);

  final Text text;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: text,
      ),
    ),
  );
}
