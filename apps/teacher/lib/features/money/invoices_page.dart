import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/cash_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../cash/today_cash.dart';
import 'collect_payment_sheet.dart';
import 'invoice_actions.dart';
import 'invoices_ahead.dart';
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
    this.groups,
    this.launch,
    this.onOpenUnpaid,
    this.cash,
    this.onOpenCash,
    this.onAddExtra,
    this.initialMonth,
    this.onOpenRules,
  });

  /// Opens the billing rules, where the day of the invoices is (null, or without `manage_settings`: not offered).
  final VoidCallback? onOpenRules;

  final MoneyAccess money;
  final StudentsAccess students;
  final ProfileAccess? profile;

  /// How a student's group pays, for the payment sheet.
  final GroupsAccess? groups;
  final LinkLauncher? launch;
  final VoidCallback? onOpenUnpaid;

  /// Today's drawer, in a row that opens the reports.
  final CashAccess? cash;
  final VoidCallback? onOpenCash;

  /// Puts a booklet or a book on everybody of a group; offered to whoever may edit invoices.
  final VoidCallback? onAddExtra;

  /// `YYYY-MM`; the tenant's current month when null.
  final String? initialMonth;

  @override
  State<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends State<InvoicesPage> with FollowsBillDays {
  String? _month;
  InvoiceFilter _filter = InvoiceFilter.all;
  String _query = '';
  TeacherCopy? _copy;
  Stream<List<InvoiceView>>? _stream;
  String? _streamKey;

  @override
  void initState() {
    super.initState();
    followBillDays(widget.profile);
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

  bool _isWanted(StudentRow? s) =>
      _query.trim().isEmpty || (s != null && studentMatches(s, _query));

  void _shift(int by) => setState(() => _month = shiftMonth(_month!, by));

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
    if (_month == null) return const Center(child: CircularProgressIndicator());
    final canCollect = context.can(kCollectPayments);
    final ways = [
      if (widget.cash != null &&
          widget.onOpenCash != null &&
          TodayCash.isFor(context))
        TodayCash(cash: widget.cash!, onOpen: widget.onOpenCash!),
      if (widget.onAddExtra != null && context.can(kEditInvoices))
        MdListRow(
          key: const Key('addExtra'),
          title: 'مبلغ على مجموعة',
          subtitle: 'ملزمة، كتاب، مراجعة',
          leading: const MdIconTile(
            Icons.menu_book_outlined,
            section: MdSection.money,
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: MdColors.of(context).textMuted,
          ),
          onTap: widget.onAddExtra,
        ),
    ];
    return StudentsById(
      students: widget.students,
      builder: (context, byId) => CreditsBuilder(
        money: widget.money,
        builder: (context, credits) => StreamBuilder<List<InvoiceView>>(
          stream: _invoices(),
          builder: (context, snap) {
            final list = snap.data;
            final shown = [
              for (final v in list ?? const <InvoiceView>[])
                if (_isWanted(byId[v.row.studentId]?.student)) v,
            ];
            final ahead = byId.isEmpty ? null : days?.comesOn(_month!);
            return ListView(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
              children: [
                MdBand(
                  section: MdSection.money,
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 14),
                  overlap: list == null ? null : _Split(list),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          MdHeaderButton(
                            key: const Key('prevMonth'),
                            tooltip: 'الشهر اللي قبله',
                            icon: Icons.chevron_left_rounded,
                            onTap: () => _shift(-1),
                          ),
                          Expanded(
                            child: Text(
                              monthLabelAr(_month!),
                              key: const Key('monthLabel'),
                              textAlign: TextAlign.center,
                              style: MdType.titleL.copyWith(
                                color: MdSection.money.on,
                              ),
                            ),
                          ),
                          MdHeaderButton(
                            key: const Key('nextMonth'),
                            tooltip: 'الشهر اللي بعده',
                            icon: Icons.chevron_right_rounded,
                            onTap: () => _shift(1),
                          ),
                        ],
                      ),
                      if (list != null) _Collected(list),
                    ],
                  ),
                ),
                if (ways.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      16,
                      12,
                      16,
                      0,
                    ),
                    child: MdListGroup(children: ways),
                  ),
                if (ahead != null && (list?.isNotEmpty ?? false))
                  InvoicesAhead(
                    key: const Key('invoicesAhead'),
                    comesOn: ahead,
                    onOpenRules: widget.onOpenRules,
                  ),
                const SizedBox(height: MdSpace.s4),
                MdChipBar(
                  children: [
                    for (final f in InvoiceFilter.values)
                      MdChip(
                        key: Key('filter:${f.name}'),
                        label: _filterLabel(f),
                        selected: _filter == f,
                        onTap: () => setState(() => _filter = f),
                      ),
                    if (widget.onOpenUnpaid != null)
                      MdChip(
                        key: const Key('openUnpaid'),
                        label: 'المتأخرات',
                        selected: false,
                        onTap: widget.onOpenUnpaid,
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 16),
                  child: MdSearchField(
                    key: const Key('invoiceSearch'),
                    hint: 'الاسم أو الموبايل',
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                if (snap.hasError)
                  const MdEmptyState(title: 'مقدرناش نحمّل الفواتير')
                else if (list == null)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  if (list.isEmpty && ahead != null)
                    InvoicesAhead(
                      key: const Key('invoicesAhead'),
                      comesOn: ahead,
                      empty: true,
                      onOpenRules: widget.onOpenRules,
                    )
                  else if (shown.isEmpty)
                    MdEmptyState(
                      title: list.isEmpty
                          ? 'مفيش فواتير'
                          : 'مفيش فاتورة بالاسم ده',
                    ),
                  for (final v in shown)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        MdSpace.s4,
                        0,
                        MdSpace.s4,
                        MdSpace.s3,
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
                                groups: widget.groups,
                                profile: widget.profile,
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

/// What the month brought in, in figures on the band.
class _Collected extends StatelessWidget {
  const _Collected(this.list);

  final List<InvoiceView> list;

  @override
  Widget build(BuildContext context) {
    var collected = Money.zero;
    for (final v in list) {
      if (v.row.status == InvoiceStatus.cancelled) continue;
      collected = collected + v.displayCollected;
    }
    final on = MdSection.money.on;
    return Column(
      key: const Key('totalCollected'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text('المحصّل', style: MdType.bodyStrong.copyWith(color: on)),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: MdRollingText(
            egp(collected),
            smallUnit: true,
            style: MdType.hero.copyWith(color: on),
          ),
        ),
      ],
    );
  }
}

/// What is still out, on paper over the band's edge: the month as a bar, paid, part paid and unpaid.
class _Split extends StatelessWidget {
  const _Split(this.list);

  final List<InvoiceView> list;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    var collected = Money.zero, part = Money.zero, none = Money.zero;
    for (final v in list) {
      if (v.row.status == InvoiceStatus.cancelled) continue;
      collected = collected + v.displayCollected;
      if (v.displayCollected.piastres > 0) {
        part = part + v.displayRemaining;
      } else {
        none = none + v.displayRemaining;
      }
    }
    return MdCard(
      raised: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MdStackedBar(
            height: 16,
            segments: [
              (value: collected.piastres, color: c.ok),
              (value: part.piastres, color: c.cautionFill),
              (value: none.piastres, color: c.warnFill),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            key: const Key('totalRemaining'),
            children: [
              Text(
                'المتبقي',
                style: MdType.bodyStrong.copyWith(color: c.textMuted),
              ),
              const SizedBox(width: MdSpace.s3),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: MdRollingText(
                    egp(part + none),
                    smallUnit: true,
                    style: MdType.headline.copyWith(color: c.text),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
