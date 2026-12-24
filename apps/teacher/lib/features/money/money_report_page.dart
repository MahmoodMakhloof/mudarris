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
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف التقارير.',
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
        _error = 'مقدرناش نحمّل التقرير. جرّب تاني.';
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
    final on = MdSection.money.on;
    final r = _report;
    Widget sum(String key, Money value, {TextStyle? style}) => MdRollingText(
      egp(value),
      key: Key(key),
      smallUnit: true,
      style: style ?? MdType.headline.copyWith(color: c.text),
    );
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.money,
          overlap: r == null
              ? null
              : MdCard(
                  raised: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MdStackedBar(
                        height: 16,
                        segments: [
                          (value: r.collected.piastres, color: c.ok),
                          (
                            value:
                                r.outstanding.piastres -
                                r.overdueOutstanding.piastres,
                            color: c.cautionFill,
                          ),
                          (
                            value: r.overdueOutstanding.piastres,
                            color: c.warnFill,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _line(
                        'المطلوب',
                        c.idle,
                        sum('reportExpected', r.expected),
                      ),
                      _line(
                        'المتبقي',
                        c.cautionFill,
                        sum('reportOutstanding', r.outstanding),
                      ),
                      _line(
                        'متأخر',
                        c.warnFill,
                        sum('reportOverdue', r.overdueOutstanding),
                      ),
                    ],
                  ),
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  MdHeaderButton(
                    key: const Key('reportPrev'),
                    tooltip: 'الشهر اللي قبله',
                    icon: Icons.chevron_left_rounded,
                    onTap: () => _shift(-1),
                  ),
                  Expanded(
                    child: Text(
                      monthLabelAr(month),
                      key: const Key('reportMonth'),
                      textAlign: TextAlign.center,
                      style: MdType.titleL.copyWith(color: on),
                    ),
                  ),
                  MdHeaderButton(
                    key: const Key('reportNext'),
                    tooltip: 'الشهر اللي بعده',
                    icon: Icons.chevron_right_rounded,
                    onTap: () => _shift(1),
                  ),
                ],
              ),
              if (r != null) ...[
                const SizedBox(height: MdSpace.s2),
                Text('المحصّل', style: MdType.bodyStrong.copyWith(color: on)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: sum(
                    'reportCollected',
                    r.collected,
                    style: MdType.hero.copyWith(color: on),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_loading)
                const Center(child: CircularProgressIndicator())
              else if (_error != null) ...[
                MdEmptyState(
                  key: Key(_offline ? 'reportOffline' : 'reportError'),
                  title: _offline
                      ? 'مفيش اتصال بالإنترنت'
                      : 'مقدرناش نحمّل التقرير',
                  body: _error,
                ),
                const SizedBox(height: MdSpace.s3),
                Center(
                  child: MdButton(
                    key: const Key('reportRetry'),
                    label: 'جرّب تاني',
                    onPressed: _load,
                  ),
                ),
              ] else if (r != null) ...[
                MdCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _count('فواتير الشهر', r.counts.invoices, 'cInvoices'),
                      _count('مسددة', r.counts.paid, 'cPaid'),
                      _count('مسددة جزئيًا', r.counts.partial, 'cPartial'),
                      _count('لسه ماتسددتش', r.counts.pending, 'cPending'),
                      _count('متأخرة', r.counts.overdue, 'cOverdue'),
                      _count('ملغاة', r.counts.cancelled, 'cCancelled'),
                    ],
                  ),
                ),
                const SizedBox(height: MdSpace.s3),
                MdCard(
                  child: _line(
                    'أرصدة الطلاب (كل الشهور)',
                    c.ok,
                    sum('reportCredit', r.creditTotal),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _line(String label, Color dot, Widget value) => Padding(
    padding: const EdgeInsetsDirectional.symmetric(vertical: 3),
    child: Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: 9),
        Expanded(child: Text(label, style: MdType.bodyStrong)),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerEnd,
            child: value,
          ),
        ),
      ],
    ),
  );

  Widget _count(String label, int n, String key) => Padding(
    padding: const EdgeInsetsDirectional.symmetric(vertical: MdSpace.s1),
    child: Row(
      children: [
        Expanded(child: Text(label, style: MdType.body)),
        Text('$n', key: Key(key), style: MdType.titleM),
      ],
    ),
  );
}
