import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/money_repository.dart';
import 'money_labels.dart';

const kViewReports = 'view_reports';

/// The month report: what was expected, collected and is outstanding. It is
/// read from the server (`GET /reports/money`), never computed from the phone's
/// own rows, so offline it says so instead of showing numbers. Needs
/// `view_reports` (fail closed).
class MoneyReportPage extends StatelessWidget {
  const MoneyReportPage({super.key, required this.money, this.initialMonth});

  final MoneyAccess money;
  final String? initialMonth;

  @override
  Widget build(BuildContext context) {
    // The gate comes before the body exists: without the permission no request
    // is ever made.
    if (!context.can(kViewReports)) {
      return const Center(
        child: MdEmptyState(
          title: 'غير متاح',
          body: 'ليس لديك صلاحية عرض التقارير.',
        ),
      );
    }
    return _ReportBody(money: money, initialMonth: initialMonth);
  }
}

class _ReportBody extends StatefulWidget {
  const _ReportBody({required this.money, this.initialMonth});

  final MoneyAccess money;
  final String? initialMonth;

  @override
  State<_ReportBody> createState() => _ReportBodyState();
}

class _ReportBodyState extends State<_ReportBody> {
  String? _month;
  MoneyReport? _report;
  String? _error;
  bool _offline = false;
  bool _loading = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final m =
        widget.initialMonth ?? (await widget.money.today()).substring(0, 7);
    if (!mounted) return;
    _month = m;
    await _load();
  }

  Future<void> _load() async {
    final month = _month!;
    final mine = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _offline = false;
    });
    try {
      final r = await widget.money.monthReport(month);
      if (!mounted || mine != _request) return;
      setState(() {
        _report = r;
        _loading = false;
      });
    } on MoneyReportException catch (e) {
      if (!mounted || mine != _request) return;
      setState(() {
        _report = null;
        _error = e.message;
        _offline = e.offline;
        _loading = false;
      });
    } on Object {
      if (!mounted || mine != _request) return;
      setState(() {
        _report = null;
        _error = 'تعذّر تحميل التقرير. حاول مرة أخرى.';
        _loading = false;
      });
    }
  }

  void _shift(int by) {
    setState(() {
      _month = shiftMonth(_month!, by);
      _report = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final month = _month;
    if (month == null) return const Center(child: CircularProgressIndicator());
    final c = MdColors.of(context);
    final r = _report;
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('reportPrev'),
              tooltip: 'الشهر السابق',
              onPressed: () => _shift(-1),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Text(
                monthLabelAr(month),
                key: const Key('reportMonth'),
                textAlign: TextAlign.center,
                style: MdType.titleL.copyWith(color: c.text),
              ),
            ),
            IconButton(
              key: const Key('reportNext'),
              tooltip: 'الشهر التالي',
              onPressed: () => _shift(1),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s4),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_error != null)
          Column(
            children: [
              MdEmptyState(
                key: Key(_offline ? 'reportOffline' : 'reportError'),
                title: _offline
                    ? 'مفيش اتصال بالإنترنت'
                    : 'تعذّر تحميل التقرير',
                body: _error,
              ),
              const SizedBox(height: MdSpace.s3),
              MdButton(
                key: const Key('reportRetry'),
                label: 'إعادة المحاولة',
                kind: MdButtonKind.secondary,
                onPressed: _load,
              ),
            ],
          )
        else if (r != null) ...[
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
                  child: MdStatCard(
                    key: const Key('reportExpected'),
                    caption: 'المطلوب',
                    value: egp(r.expected),
                  ),
                ),
              ),
              Expanded(
                child: MdStatCard(
                  key: const Key('reportCollected'),
                  caption: 'المحصّل',
                  value: egp(r.collected),
                ),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
                  child: MdStatCard(
                    key: const Key('reportOutstanding'),
                    caption: 'المتبقي',
                    value: egp(r.outstanding),
                  ),
                ),
              ),
              Expanded(
                child: MdStatCard(
                  key: const Key('reportOverdue'),
                  caption: 'متأخر',
                  value: egp(r.overdueOutstanding),
                ),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          MdStatCard(
            key: const Key('reportCredit'),
            caption: 'أرصدة الطلاب (كل الشهور)',
            value: egp(r.creditTotal),
          ),
          const SizedBox(height: MdSpace.s4),
          MdCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _count('فواتير الشهر', r.counts.invoices, 'cInvoices'),
                _count('مسددة', r.counts.paid, 'cPaid'),
                _count('مسددة جزئيًا', r.counts.partial, 'cPartial'),
                _count('غير مسددة', r.counts.pending, 'cPending'),
                _count('متأخرة', r.counts.overdue, 'cOverdue'),
                _count('ملغاة', r.counts.cancelled, 'cCancelled'),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _count(String label, int n, String key) => Padding(
    padding: const EdgeInsetsDirectional.symmetric(vertical: MdSpace.s1),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text('$n', key: Key(key)),
      ],
    ),
  );
}
