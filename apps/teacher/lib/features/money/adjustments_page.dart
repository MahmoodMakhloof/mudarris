import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/students_repository.dart';
import 'money_labels.dart';
import 'money_support.dart';

/// `+20.00 ج.م` / `-20.00 ج.م`, western digits.
String signedEgp(Money m) => m.isNegative ? egp(m) : '+${egp(m)}';

/// Repricing proposals the server made for invoices that are already paid (a fee
/// or discount changed). Viewing needs `view_invoices`; deciding needs
/// `edit_invoices` (both fail closed).
class AdjustmentsPage extends StatelessWidget {
  const AdjustmentsPage({
    super.key,
    required this.money,
    required this.students,
  });

  final MoneyAccess money;
  final StudentsAccess students;

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewInvoices)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف الفواتير.',
        ),
      );
    }
    final canAct = context.can(kEditInvoices);
    return StudentsById(
      students: students,
      builder: (context, byId) => StreamBuilder<List<InvoiceAdjustmentRow>>(
        stream: money.watchAdjustments(),
        builder: (context, snap) {
          if (snap.hasError) {
            return const Center(
              child: MdEmptyState(title: 'مقدرناش نحمّل التعديلات'),
            );
          }
          final list = snap.data;
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return const Center(
              child: MdEmptyState(
                title: 'مفيش تعديلات مقترحة',
                icon: Icons.verified_outlined,
                section: MdSection.money,
              ),
            );
          }
          return ListView(
            padding: const EdgeInsetsDirectional.all(MdSpace.s4),
            children: [
              for (final a in list)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: _AdjustmentCard(
                    adjustment: a,
                    studentName: byId[a.studentId]?.student.name ?? '—',
                    canAct: canAct,
                    money: money,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AdjustmentCard extends StatefulWidget {
  const _AdjustmentCard({
    required this.adjustment,
    required this.studentName,
    required this.canAct,
    required this.money,
  });

  final InvoiceAdjustmentRow adjustment;
  final String studentName;
  final bool canAct;
  final MoneyAccess money;

  @override
  State<_AdjustmentCard> createState() => _AdjustmentCardState();
}

class _AdjustmentCardState extends State<_AdjustmentCard> {
  bool _busy = false;

  Future<void> _decide(bool confirm) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (confirm) {
        await widget.money.confirmAdjustment(widget.adjustment.id);
      } else {
        await widget.money.dismissAdjustment(widget.adjustment.id);
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(moneyErrorAr(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final a = widget.adjustment;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.studentName,
            style: MdType.titleM.copyWith(color: c.text),
          ),
          Text(
            '${monthLabelAr(a.month)} - ${adjustmentReasonAr(a.reason)}',
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s2),
          Text(
            signedEgp(a.delta),
            key: Key('adjustmentDelta:${a.id}'),
            style: MdType.displayL.copyWith(color: c.text),
          ),
          if (a.note != null && a.note!.isNotEmpty)
            Text(a.note!, style: MdType.bodyS.copyWith(color: c.textMuted)),
          if (widget.canAct) ...[
            const SizedBox(height: MdSpace.s3),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: MdSpace.s2,
              runSpacing: MdSpace.s2,
              children: [
                MdButton(
                  key: Key('dismiss:${a.id}'),
                  label: 'سيبها زي ما هي',
                  kind: MdButtonKind.ghost,
                  dense: true,
                  onPressed: _busy ? null : () => _decide(false),
                ),
                MdButton(
                  key: Key('confirm:${a.id}'),
                  label: a.delta.isNegative
                      ? 'نزّل ${egp(Money(-a.delta.piastres))}'
                      : 'زوّد ${egp(a.delta)}',
                  dense: true,
                  onPressed: _busy ? null : () => _decide(true),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
