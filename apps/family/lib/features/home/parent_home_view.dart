import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';
import 'home_sections.dart';

/// The parent home: everything the student sees plus the money card.
class ParentHomeView extends StatelessWidget {
  const ParentHomeView(this.home, {super.key, this.banner});

  final ParentHome home;
  final Widget? banner;

  @override
  Widget build(BuildContext context) {
    return HomeScroll(
      children: [
        ?banner,
        DateHeader(home.today),
        TeacherHero(teacher: home.teacher, student: home.student),
        MoneyCard(home.money),
        GroupCard(home.student),
        AttendanceCard(home.attendance),
        HomeworkCard(home.homework),
        LatestExamCard(home.latestExam),
      ],
    );
  }
}

(String, MdPillTone) _invoicePill(FamilyInvoice i) => switch (i.status) {
  FamilyInvoiceStatus.paid => (invoicePaid, MdPillTone.ok),
  FamilyInvoiceStatus.partial => (invoicePartial, MdPillTone.gold),
  FamilyInvoiceStatus.pending => (invoicePending, MdPillTone.neutral),
  FamilyInvoiceStatus.overdue => (invoiceOverdue, MdPillTone.warn),
  FamilyInvoiceStatus.cancelled => (invoiceCancelled, MdPillTone.neutral),
  FamilyInvoiceStatus.unknown => (i.statusRaw, MdPillTone.neutral),
};

String _method(FamilyPaymentMethod? m) => switch (m) {
  FamilyPaymentMethod.cash => methodCash,
  FamilyPaymentMethod.instapay => methodInstapay,
  FamilyPaymentMethod.wallet => methodWallet,
  FamilyPaymentMethod.other => methodOther,
  _ => '',
};

class MoneyCard extends StatelessWidget {
  const MoneyCard(this.money, {super.key});
  final HomeMoney money;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final inv = money.currentInvoice;
    final pay = money.lastPayment;
    final muted = MdType.caption.copyWith(color: c.textMuted);

    Widget line(String label, Widget value) => Padding(
      padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: MdType.body)),
          value,
        ],
      ),
    );

    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  moneyTitle,
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
              if (inv != null)
                Builder(
                  builder: (_) {
                    final (label, tone) = _invoicePill(inv);
                    return MdPill(
                      key: const Key('invoice-pill'),
                      label: label,
                      tone: tone,
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          if (inv == null)
            Text(
              moneyNoInvoice,
              style: MdType.body.copyWith(color: c.textMuted),
            )
          else ...[
            Text('${monthYear(inv.month)} · $moneyRemaining', style: muted),
            AmountText(inv.remaining, size: AmountSize.hero),
            const SizedBox(height: MdSpace.s1),
            Text('$moneyPayBy: ${fullDate(inv.payBy)}', style: muted),
          ],
          const Divider(height: MdSpace.s5),
          line(moneyOutstanding, AmountText(money.outstandingTotal)),
          if (money.creditBalance.piastres > 0)
            line(moneyCredit, AmountText(money.creditBalance)),
          if (pay != null) ...[
            line(moneyLastPayment, AmountText(pay.amount)),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
              child: Text(
                [
                  fullDate(pay.paidOn),
                  if (_method(pay.method).isNotEmpty) _method(pay.method),
                ].join(' · '),
                style: muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
