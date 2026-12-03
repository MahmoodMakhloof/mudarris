import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';

String paymentKindLabel(FamilyPaymentKind k) => switch (k) {
  FamilyPaymentKind.payment => paymentKindPayment,
  FamilyPaymentKind.creditApplied => paymentKindCredit,
  FamilyPaymentKind.refund => paymentKindRefund,
  FamilyPaymentKind.unknown => genericUnknown,
};

String paymentMethodLabel(FamilyPaymentMethod? m) => switch (m) {
  FamilyPaymentMethod.cash => payMethodCash,
  FamilyPaymentMethod.instapay => payMethodInstapay,
  FamilyPaymentMethod.wallet => payMethodWallet,
  FamilyPaymentMethod.other => payMethodOther,
  _ => '',
};

/// A refund carries a minus sign and the warn colour: the server's amount is
/// unsigned, and money going back must not read as money received. The sign is
/// laid out left-to-right with the number, as the digits are.
Widget _amount(FamilyPayment p, MdColors c) {
  if (p.kind != FamilyPaymentKind.refund) return AmountText(p.amount);
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('−', style: MdType.bodyStrong.copyWith(color: c.warn)),
        AmountText(p.amount, color: c.warn),
      ],
    ),
  );
}

/// One payment row: kind, method, amount, date and the month it was for (a dash
/// when the server has none, e.g. a refund).
class PaymentTile extends StatelessWidget {
  const PaymentTile(this.payment, {super.key});
  final FamilyPayment payment;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final p = payment;
    final muted = MdType.caption.copyWith(color: c.textMuted);
    final method = paymentMethodLabel(p.method);
    return Padding(
      key: Key('payment-${p.id}'),
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
      child: MdCard(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    paymentKindLabel(p.kind),
                    style: MdType.bodyStrong.copyWith(color: c.text),
                  ),
                  const SizedBox(height: MdSpace.s1),
                  Text(
                    p.month == null ? moneyDash : monthYear(p.month!),
                    style: muted,
                  ),
                  Row(
                    children: [
                      Text(fullDate(p.paidOn), style: muted),
                      if (method.isNotEmpty) ...[
                        Text(' · ', style: muted),
                        Text(method, style: muted),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            _amount(p, c),
          ],
        ),
      ),
    );
  }
}
