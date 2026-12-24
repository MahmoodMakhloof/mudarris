import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';

(String, MdPillTone) invoicePill(FamilyInvoice i) => switch (i.status) {
  FamilyInvoiceStatus.paid => (invoicePaid, MdPillTone.ok),
  FamilyInvoiceStatus.partial => (invoicePartial, MdPillTone.caution),
  FamilyInvoiceStatus.pending => (invoicePending, MdPillTone.neutral),
  FamilyInvoiceStatus.overdue => (invoiceOverdue, MdPillTone.warn),
  FamilyInvoiceStatus.cancelled => (invoiceCancelled, MdPillTone.neutral),
  FamilyInvoiceStatus.unknown => (genericUnknown, MdPillTone.neutral),
};

/// Why a cancelled invoice was cancelled; null when the server sent none.
String? cancelReasonLabel(FamilyCancelReason? r) => switch (r) {
  FamilyCancelReason.manual => cancelManual,
  FamilyCancelReason.holiday => cancelHoliday,
  FamilyCancelReason.noSessions => cancelNoSessions,
  _ => null,
};

/// How much of the invoice is paid: green, then what is left in amber, or red
/// once it is overdue.
class InvoiceBar extends StatelessWidget {
  const InvoiceBar(this.invoice, {super.key});
  final FamilyInvoice invoice;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MdStackedBar(
      height: 9,
      segments: [
        (value: invoice.paid.piastres, color: c.ok),
        (
          value: invoice.remaining.piastres,
          color: invoice.status == FamilyInvoiceStatus.overdue
              ? c.warnFill
              : c.cautionFill,
        ),
      ],
    );
  }
}

/// The month's own part of an invoice: what is left of it without the booklets and books.
Money monthPartOf(FamilyInvoice i) =>
    i.extras.fold(i.net, (left, x) => left - x.amount);

/// One invoice: month, status pill, paid of net, what it is made of when a booklet or a book is on it, remaining and
/// pay-by date. A cancelled invoice is muted and carries its reason.
class InvoiceTile extends StatelessWidget {
  const InvoiceTile(this.invoice, {super.key});
  final FamilyInvoice invoice;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final i = invoice;
    final cancelled = i.status == FamilyInvoiceStatus.cancelled;
    final (label, tone) = invoicePill(i);
    final muted = MdType.caption.copyWith(color: c.textMuted);
    final reason = cancelled ? cancelReasonLabel(i.cancelReason) : null;
    // A cancelled invoice is muted by colour (readable contrast), not Opacity.
    final ink = cancelled ? c.textMuted : c.text;
    final card = MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  monthYear(i.month),
                  style: MdType.bodyStrong.copyWith(color: ink),
                ),
              ),
              MdPill(label: label, tone: tone),
            ],
          ),
          if (reason != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
              child: Text(reason, style: muted),
            ),
          const SizedBox(height: MdSpace.s2),
          Row(
            children: [
              Text('$moneyPaid ', style: muted),
              AmountText(i.paid, color: cancelled ? c.textMuted : null),
              Text(' $moneyOf ', style: muted),
              AmountText(i.net, color: cancelled ? c.textMuted : null),
            ],
          ),
          if (!cancelled) ...[
            const SizedBox(height: MdSpace.s2),
            InvoiceBar(i),
            const SizedBox(height: MdSpace.s2),
            if (i.extras.isNotEmpty) ...[
              _Part(moneyMonthPart, monthPartOf(i)),
              for (final x in i.extras) _Part(x.title, x.amount),
              Divider(color: c.hairline, height: MdSpace.s4),
            ],
            Row(
              children: [
                Text('$moneyRemaining ', style: muted),
                AmountText(
                  i.remaining,
                  color: i.status == FamilyInvoiceStatus.overdue
                      ? c.warn
                      : null,
                ),
              ],
            ),
            // Nothing left to pay: no last day to pay it either.
            if (i.remaining.piastres > 0) ...[
              const SizedBox(height: MdSpace.s1),
              Text('$moneyPayBy: ${fullDate(i.payBy)}', style: muted),
            ],
          ],
        ],
      ),
    );
    return Padding(
      key: Key(cancelled ? 'invoice-cancelled-${i.id}' : 'invoice-${i.id}'),
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
      child: card,
    );
  }
}

class _Part extends StatelessWidget {
  const _Part(this.name, this.amount);

  final String name;
  final Money amount;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(name, style: MdType.body.copyWith(color: c.text)),
          ),
          const SizedBox(width: MdSpace.s2),
          AmountText(amount),
        ],
      ),
    );
  }
}
