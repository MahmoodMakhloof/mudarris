import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import 'collect_payment_sheet.dart';
import 'invoice_actions.dart';
import 'money_labels.dart';
import 'money_support.dart';
import 'receipt_share.dart';

enum InvoiceFilter { all, open, paid }

Set<InvoiceStatus>? _statusesOf(InvoiceFilter f) => switch (f) {
  InvoiceFilter.all => null,
  InvoiceFilter.open => {InvoiceStatus.pending, InvoiceStatus.partial},
  InvoiceFilter.paid => {InvoiceStatus.paid},
};

String _filterLabel(InvoiceFilter f) => switch (f) {
  InvoiceFilter.all => 'الكل',
  InvoiceFilter.open => 'غير مسدد',
  InvoiceFilter.paid => 'مسدد',
};

/// The invoices of one month (the الحسابات tab). Viewing needs `view_invoices`;
/// collecting needs `collect_payments` (both fail closed). The server generates the
/// invoices; this only reads them and overlays the device's unconfirmed payments.
class InvoicesPage extends StatefulWidget {
  const InvoicesPage({
    super.key,
    required this.money,
    required this.students,
    this.profile,
    this.launch,
    this.onOpenUnpaid,
    this.initialMonth,
  });

  final MoneyAccess money;
  final StudentsAccess students;
  final ProfileAccess? profile;
  final LinkLauncher? launch;
  final VoidCallback? onOpenUnpaid;

  /// `YYYY-MM`; the tenant's current month when null.
  final String? initialMonth;

  @override
  State<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends State<InvoicesPage> {
  String? _month;
  InvoiceFilter _filter = InvoiceFilter.all;
  TeacherCopy? _copy;
  Stream<List<InvoiceView>>? _stream;
  String? _streamKey;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final m =
        widget.initialMonth ?? (await widget.money.today()).substring(0, 7);
    final copy = await loadTeacherCopy(widget.profile);
    if (!mounted) return;
    setState(() {
      _month = m;
      _copy = copy;
    });
  }

  Stream<List<InvoiceView>> _invoices() {
    final key = '$_month|${_filter.name}';
    if (_streamKey != key) {
      _streamKey = key;
      _stream = widget.money.watchInvoices(
        month: _month,
        statuses: _statusesOf(_filter),
      );
    }
    return _stream!;
  }

  void _shift(int by) => setState(() => _month = shiftMonth(_month!, by));

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewInvoices)) {
      return const Center(
        child: MdEmptyState(
          title: 'غير متاح',
          body: 'ليس لديك صلاحية عرض الفواتير.',
        ),
      );
    }
    if (_month == null) return const Center(child: CircularProgressIndicator());
    final canCollect = context.can(kCollectPayments);
    final c = MdColors.of(context);
    return StudentsById(
      students: widget.students,
      builder: (context, byId) => CreditsBuilder(
        money: widget.money,
        builder: (context, credits) => StreamBuilder<List<InvoiceView>>(
          stream: _invoices(),
          builder: (context, snap) {
            final list = snap.data;
            return ListView(
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              children: [
                Row(
                  children: [
                    IconButton(
                      key: const Key('prevMonth'),
                      tooltip: 'الشهر السابق',
                      onPressed: () => _shift(-1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                    Expanded(
                      child: Text(
                        monthLabelAr(_month!),
                        key: const Key('monthLabel'),
                        textAlign: TextAlign.center,
                        style: MdType.titleL.copyWith(color: c.text),
                      ),
                    ),
                    IconButton(
                      key: const Key('nextMonth'),
                      tooltip: 'الشهر التالي',
                      onPressed: () => _shift(1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                  ],
                ),
                Wrap(
                  spacing: MdSpace.s2,
                  children: [
                    for (final f in InvoiceFilter.values)
                      InkWell(
                        key: Key('filter:${f.name}'),
                        borderRadius: BorderRadius.circular(MdRadius.pill),
                        onTap: () => setState(() => _filter = f),
                        child: MdPill(
                          label: _filterLabel(f),
                          tone: _filter == f
                              ? MdPillTone.gold
                              : MdPillTone.neutral,
                        ),
                      ),
                    if (widget.onOpenUnpaid != null)
                      InkWell(
                        key: const Key('openUnpaid'),
                        borderRadius: BorderRadius.circular(MdRadius.pill),
                        onTap: widget.onOpenUnpaid,
                        child: const MdPill(
                          label: 'المتأخرات',
                          tone: MdPillTone.goldOutline,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: MdSpace.s4),
                if (snap.hasError)
                  const MdEmptyState(title: 'تعذّر تحميل الفواتير')
                else if (list == null)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  _Totals(list),
                  const SizedBox(height: MdSpace.s4),
                  if (list.isEmpty) const MdEmptyState(title: 'لا توجد فواتير'),
                  for (final v in list)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        bottom: MdSpace.s2,
                      ),
                      child: ActionableInvoiceCard(
                        money: widget.money,
                        credits: credits,
                        view: v,
                        studentName: byId[v.row.studentId]?.student.name ?? '—',
                        onCollect: canCollect && byId[v.row.studentId] != null
                            ? () => runCollectFlow(
                                context,
                                money: widget.money,
                                student: byId[v.row.studentId]!.student,
                                month: v.row.month,
                                remaining: v.displayRemaining,
                                copy: _copy,
                                launch: widget.launch,
                              )
                            : null,
                      ),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals(this.list);

  final List<InvoiceView> list;

  @override
  Widget build(BuildContext context) {
    var collected = Money.zero;
    var remaining = Money.zero;
    for (final v in list) {
      if (v.row.status == InvoiceStatus.cancelled) continue;
      collected = collected + v.displayCollected;
      remaining = remaining + v.displayRemaining;
    }
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
            child: MdStatCard(
              key: const Key('totalCollected'),
              caption: 'المحصّل',
              value: egp(collected),
            ),
          ),
        ),
        Expanded(
          child: MdStatCard(
            key: const Key('totalRemaining'),
            caption: 'المتبقي',
            value: egp(remaining),
          ),
        ),
      ],
    );
  }
}
