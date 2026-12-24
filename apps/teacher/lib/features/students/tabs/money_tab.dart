import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../data/repos/money_repository.dart';
import '../../money/collect_payment_sheet.dart';
import '../../money/invoice_actions.dart';
import '../../money/money_labels.dart';
import '../student_tabs.dart';

/// The student's invoices and a collect button. The tab needs `view_invoices`;
/// the collect actions need `collect_payments` (both fail closed).
// Fail closed by design: a user with collect_payments but WITHOUT view_invoices
// gets no money tab, no invoices page and no unpaid page, so no collect surface
// (collecting blind is poor UX). The server still accepts their commands. Do not
// loosen this gate to "fix" it; it is a product decision.
final StudentTab moneyTab = StudentTab(
  id: 'money',
  icon: Icons.account_balance_wallet_outlined,
  section: MdSection.money,
  title: 'الحسابات',
  permission: kViewInvoices,
  builder: (context, ctx) => MoneyTab(ctx: ctx),
);

class MoneyTab extends StatelessWidget {
  const MoneyTab({super.key, required this.ctx});

  final StudentTabContext ctx;

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewInvoices)) return const SizedBox.shrink();
    final money = ctx.money;
    if (money == null) {
      return const Center(child: Text('مش متاح دلوقتي.'));
    }
    final canCollect = context.can(kCollectPayments);
    final canEdit = context.can(kEditInvoices);
    final student = ctx.student;
    Future<void> collect(String? month, Money? remaining) async {
      final m = month ?? (await money.today()).substring(0, 7);
      if (!context.mounted) return;
      await runCollectFlow(
        context,
        money: money,
        student: student,
        month: m,
        remaining: remaining,
        groups: ctx.groups,
        profile: ctx.profile,
        copy: ctx.copy,
        launch: ctx.launch,
      );
    }

    return CreditsBuilder(
      money: money,
      builder: (context, credits) => StreamBuilder<List<InvoiceView>>(
        stream: money.watchInvoices(studentId: student.id),
        builder: (context, snap) {
          if (snap.hasError) {
            return const Center(
              child: MdEmptyState(title: 'مقدرناش نحمّل الفواتير'),
            );
          }
          final list = snap.data;
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          var owed = Money.zero;
          for (final v in list) {
            if (v.row.status == InvoiceStatus.cancelled) continue;
            owed = owed + v.displayRemaining;
          }
          return ListView(
            padding: const EdgeInsetsDirectional.all(MdSpace.s4),
            children: [
              MdStatCard(
                key: const Key('studentOwed'),
                caption: 'إجمالي المتبقي على الطالب',
                value: egp(owed),
                badge: list.any((v) => v.overdue) ? 'متأخر' : null,
              ),
              if (canCollect) ...[
                const SizedBox(height: MdSpace.s4),
                MdButton(
                  key: const Key('collectCurrent'),
                  label: 'تحصيل دفعة',
                  icon: Icons.payments_outlined,
                  onPressed: () => collect(null, null),
                ),
              ],
              if (canEdit) ...[
                const SizedBox(height: MdSpace.s2),
                MdButton(
                  key: const Key('createInvoice'),
                  label: 'إنشاء فاتورة لشهر',
                  kind: MdButtonKind.secondary,
                  onPressed: () async {
                    final m = (await money.today()).substring(0, 7);
                    if (!context.mounted) return;
                    await showCreateInvoiceDialog(
                      context,
                      money: money,
                      studentId: student.id,
                      studentName: student.name,
                      month: m,
                    );
                  },
                ),
              ],
              const SizedBox(height: MdSpace.s4),
              if (list.isEmpty) const MdEmptyState(title: 'لسه مفيش فواتير'),
              for (final v in list)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: ActionableInvoiceCard(
                    money: money,
                    credits: credits,
                    view: v,
                    studentName: student.name,
                    showStudent: false,
                    onCollect: canCollect
                        ? () => collect(v.row.month, v.displayRemaining)
                        : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
