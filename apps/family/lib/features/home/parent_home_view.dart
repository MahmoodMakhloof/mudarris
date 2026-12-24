import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';
import '../classes/class_cards.dart';
import '../money/invoice_tile.dart' show InvoiceBar, invoicePill;
import '../shell/shell_cubit.dart' show ShellTab;
import '../shell/shell_links.dart';
import 'home_sections.dart';

/// The parent home: everything the student sees plus the money card.
class ParentHomeView extends StatelessWidget {
  const ParentHomeView(this.home, {super.key, this.banner});

  final ParentHome home;
  final Widget? banner;

  @override
  Widget build(BuildContext context) {
    final classes = HomeClasses.of(
      student: home.student,
      changes: home.classChanges,
      last: home.lastClass,
      today: home.today,
    );
    return HomeScroll(
      band: HomeBand(today: home.today, exam: home.latestExam),
      children: [
        ?banner,
        if (!classes.isEmpty) ClassesCard(classes),
        MonthCards(attendance: home.attendance, homework: home.homework),
        MoneyBlock(home.money),
        MoneyCard(home.money),
        TeacherCard(teacher: home.teacher, student: home.student),
      ],
    );
  }
}

String _method(FamilyPaymentMethod? m) => switch (m) {
  FamilyPaymentMethod.cash => methodCash,
  FamilyPaymentMethod.instapay => methodInstapay,
  FamilyPaymentMethod.wallet => methodWallet,
  FamilyPaymentMethod.other => methodOther,
  _ => '',
};

/// What is left of this month's invoice, in large figures on the money colour; a tap opens the accounts.
class MoneyBlock extends StatelessWidget {
  const MoneyBlock(this.money, {super.key});
  final HomeMoney money;

  @override
  Widget build(BuildContext context) {
    final inv = money.currentInvoice;
    final links = ShellLinks.of(context);
    final open = links == null ? null : () => links.openTab(ShellTab.accounts);
    if (inv == null) {
      return MdBlock(
        section: MdSection.money,
        label: moneyTitle,
        value: Text(
          moneyNoInvoice,
          style: MdType.titleL.copyWith(color: MdSection.money.on),
        ),
        onTap: open,
      );
    }
    final (label, tone) = invoicePill(inv);
    return MdBlock(
      section: MdSection.money,
      label: '${monthYear(inv.month)}، $moneyRemaining',
      trailing: MdPill(
        key: const Key('invoice-pill'),
        label: label,
        tone: tone,
      ),
      value: AmountText(inv.remaining, size: AmountSize.hero),
      note: inv.remaining.piastres > 0
          ? '$moneyPayBy: ${fullDate(inv.payBy)}'
          : null,
      onTap: open,
      below: OnPaperStrip(children: [Expanded(child: InvoiceBar(inv))]),
    );
  }
}

/// The rest of the account, quietly: everything owed, money paid ahead and the last payment.
class MoneyCard extends StatelessWidget {
  const MoneyCard(this.money, {super.key});
  final HomeMoney money;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final pay = money.lastPayment;
    final muted = MdType.caption.copyWith(color: c.textMuted);

    Widget line(String label, Widget value, {bool first = false}) => Padding(
      padding: EdgeInsetsDirectional.only(top: first ? 0 : MdSpace.s2),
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
          line(
            moneyOutstanding,
            AmountText(money.outstandingTotal),
            first: true,
          ),
          if (money.creditBalance.piastres > 0) ...[
            line(moneyCredit, AmountText(money.creditBalance)),
            Text(moneyCreditFor(money.classesLeft), style: muted),
          ],
          if (pay != null) ...[
            line(moneyLastPayment, AmountText(pay.amount)),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
              child: Text(
                [
                  fullDate(pay.paidOn),
                  if (_method(pay.method).isNotEmpty) _method(pay.method),
                ].join('، '),
                style: muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
