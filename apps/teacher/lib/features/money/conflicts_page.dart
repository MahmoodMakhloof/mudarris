import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/students_repository.dart';
import 'credit_sheet.dart';
import 'money_labels.dart';
import 'money_support.dart';

String _explain(MoneyConflictKind k) => switch (k) {
  MoneyConflictKind.overpayment =>
    'اتدفع أكتر من المطلوب، غالبًا لأن اتنين حصّلوا من نفس الطالب. الزيادة محفوظة له رصيد للشهر الجاي.',
  MoneyConflictKind.voidedPayment =>
    'الدفعة دي اتسجّلت من موبايل تاني، واتلغت من غير ما اللي لغاها يشوفها. لو الفلوس اتدفعت فعلًا، رجّعها.',
  MoneyConflictKind.creditOverdrawn =>
    'اتدفع من رصيد الطالب، وبعدها الرصيد نفسه اتلغى، فبقى عليه الفرق. راجع حسابه.',
  MoneyConflictKind.unknown => 'محتاجة نسخة أحدث من التطبيق عشان تتراجع.',
};

/// What accepting it as it is means for each kind, on the button.
String _acceptLabel(MoneyConflictKind k) => switch (k) {
  MoneyConflictKind.overpayment => 'سيبها رصيد له',
  MoneyConflictKind.voidedPayment => 'سيبها ملغية',
  MoneyConflictKind.creditOverdrawn ||
  MoneyConflictKind.unknown => 'تمام، راجعتها',
};

/// The open money conflicts. Viewing needs `view_payments` (the feed delivers
/// nothing without it); acting needs `edit_invoices`. Both fail closed.
class ConflictsPage extends StatelessWidget {
  const ConflictsPage({super.key, required this.money, required this.students});

  final MoneyAccess money;
  final StudentsAccess students;

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewPayments)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف المدفوعات.',
        ),
      );
    }
    final canAct = context.can(kEditInvoices);
    return StudentsById(
      students: students,
      builder: (context, byId) => StreamBuilder<Map<String, Money>>(
        stream: money.watchCredits(),
        builder: (context, creditSnap) => StreamBuilder<List<MoneyConflictRow>>(
          stream: money.watchConflicts(),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: MdEmptyState(title: 'مقدرناش نحمّل الدفعات'),
              );
            }
            final list = snap.data;
            if (list == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (list.isEmpty) {
              return const Center(
                child: MdEmptyState(
                  title: 'مفيش دفعات محتاجة مراجعة',
                  icon: Icons.verified_outlined,
                  section: MdSection.money,
                ),
              );
            }
            return ListView(
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              children: [
                for (final c in list)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      bottom: MdSpace.s2,
                    ),
                    child: _ConflictCard(
                      conflict: c,
                      studentName: byId[c.studentId]?.student.name ?? '—',
                      balance: creditSnap.data?[c.studentId] ?? Money.zero,
                      canAct: canAct,
                      money: money,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ConflictCard extends StatefulWidget {
  const _ConflictCard({
    required this.conflict,
    required this.studentName,
    required this.balance,
    required this.canAct,
    required this.money,
  });

  final MoneyConflictRow conflict;
  final String studentName;
  final Money balance;
  final bool canAct;
  final MoneyAccess money;

  @override
  State<_ConflictCard> createState() => _ConflictCardState();
}

class _ConflictCardState extends State<_ConflictCard> {
  bool _busy = false;

  Future<void> _resolve(ConflictAction action) async {
    if (_busy) return;
    final c = widget.conflict;
    final ok = await showMoneyConfirm(
      context,
      title: action == ConflictAction.acknowledge
          ? '${_acceptLabel(c.kind)}؟'
          : 'رجّع الدفعة؟',
      body: action == ConflictAction.acknowledge
          ? 'هيتسجّل إنك راجعتها، ومش هتظهر هنا تاني.'
          : 'هتتحسب من جديد على الفاتورة.',
      confirmLabel: action == ConflictAction.acknowledge
          ? 'تمام'
          : 'رجّع الدفعة',
      cancelLabel: 'رجوع',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.money.resolveConflict(c.id, action);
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

  Future<void> _refund() async {
    final c = widget.conflict;
    final cap = widget.balance.piastres < c.amount.piastres
        ? widget.balance
        : c.amount;
    await showCreditSheet(
      context,
      money: widget.money,
      mode: CreditMode.refund,
      studentId: c.studentId,
      studentName: widget.studentName,
      balance: widget.balance,
      suggested: cap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final k = widget.conflict;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.studentName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MdType.titleM.copyWith(color: c.text, height: 1.25),
                ),
              ),
              MdPill(label: conflictKindAr(k.kind), tone: MdPillTone.warn),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          Text(
            egp(k.amount),
            key: Key('conflictAmount:${k.id}'),
            style: MdType.displayL.copyWith(color: c.text),
          ),
          const SizedBox(height: MdSpace.s2),
          Text(
            _explain(k.kind),
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
          if (widget.canAct) ...[
            const SizedBox(height: MdSpace.s3),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: MdSpace.s2,
              runSpacing: MdSpace.s2,
              children: [
                MdButton(
                  key: Key('ack:${k.id}'),
                  label: _acceptLabel(k.kind),
                  kind: MdButtonKind.ghost,
                  dense: true,
                  onPressed: _busy
                      ? null
                      : () => _resolve(ConflictAction.acknowledge),
                ),
                if (k.kind == MoneyConflictKind.overpayment)
                  MdButton(
                    key: Key('refund:${k.id}'),
                    label: 'رجّعها كاش',
                    dense: true,
                    onPressed: _busy || widget.balance.piastres <= 0
                        ? null
                        : _refund,
                  ),
                if (k.kind == MoneyConflictKind.voidedPayment)
                  MdButton(
                    key: Key('restore:${k.id}'),
                    label: 'رجّع الدفعة',
                    dense: true,
                    onPressed: _busy
                        ? null
                        : () => _resolve(ConflictAction.restorePayment),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
