import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../core/day_label.dart';
import '../../core/tenant_clock.dart';
import '../../core/time_label.dart';
import '../../data/repos/cash_repository.dart';
import '../../data/repos/expenses_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/staff_repository.dart';
import '../../data/repos/students_repository.dart';
import '../auth/auth_cubit.dart';
import '../classes/class_words.dart' show chatPickerUri;
import '../money/money_labels.dart';
import '../money/money_report_page.dart';
import '../money/receipt_share.dart' show LinkLauncher, launchExternal;
import 'cash_sums.dart';
import 'expense_sheet.dart';

enum ReportView {
  /// The drawer of one day: what was taken, by what and by whom.
  day('اليوم'),

  /// A month: taken, spent, and what is left.
  month('الشهر'),

  /// A month's invoices: asked for, paid and overdue. From the server.
  invoices('الفواتير');

  const ReportView(this.label);
  final String label;
}

/// المزيد > التقارير. The money by the day it moved, from this phone's own data, so a drawer is closed without the net; and
/// the invoices of a month from the server. Needs `view_reports`; the drawer needs `view_payments` too (fail closed).
class ReportsPage extends StatefulWidget {
  const ReportsPage({
    super.key,
    required this.money,
    required this.cash,
    required this.expenses,
    this.students,
    this.staff,
    this.launch,
    this.initial = ReportView.day,
  });

  final MoneyAccess money;
  final CashAccess cash;
  final ExpensesAccess expenses;
  final StudentsAccess? students;

  /// Where the names of who took the money come from, when somebody may see them.
  final StaffAccess? staff;
  final LinkLauncher? launch;
  final ReportView initial;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  late ReportView _view = widget.initial;
  String? _today;

  /// A day picked from the month; today without one.
  String? _day;
  Map<String, String> _names = const {};
  Map<String, StudentRow> _students = const {};
  StreamSubscription<Object?>? _studentsSub;

  @override
  void initState() {
    super.initState();
    widget.cash.today().then((t) {
      if (mounted) setState(() => _today = t);
    });
    _studentsSub = widget.students?.watch().listen((l) {
      if (!mounted) return;
      setState(() => _students = {for (final e in l) e.student.id: e.student});
    });
    _loadNames();
  }

  @override
  void dispose() {
    _studentsSub?.cancel();
    super.dispose();
  }

  /// The names of the last visit at once, then the server's.
  Future<void> _loadNames() async {
    try {
      final kept = await widget.cash.names();
      if (mounted) setState(() => _names = kept);
      if (!mounted || !context.canNow('manage_employees')) return;
      final list = await widget.staff?.list();
      if (list == null) return;
      final now = {for (final s in list) s.id: s.displayName};
      await widget.cash.keepNames(now);
      if (mounted) setState(() => _names = now);
    } on Object {
      // Offline: the names of the last visit stay.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewReports)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف التقارير.',
        ),
      );
    }
    if (!context.can(kViewPayments)) {
      return MoneyReportPage(money: widget.money);
    }
    final today = _today;
    if (today == null) return const Center(child: CircularProgressIndicator());
    final state = context.watch<AuthCubit>().state;
    final people = _People(
      me: claimsOf(state)?.userId ?? '',
      myName: state is AuthReady ? state.user.displayName : '',
      names: _names,
    );
    return Column(
      children: [
        MdBand(
          section: MdSection.money,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
          child: Row(
            spacing: 8,
            children: [
              for (final v in ReportView.values)
                MdChip(
                  key: Key('report:${v.name}'),
                  label: v.label,
                  selected: v == _view,
                  onTap: () => setState(() {
                    _view = v;
                    _day = null;
                  }),
                ),
            ],
          ),
        ),
        Expanded(
          child: switch (_view) {
            ReportView.day => _Day(
              cash: widget.cash,
              expenses: widget.expenses,
              today: today,
              date: _day ?? today,
              people: people,
              students: _students,
              launch: widget.launch,
            ),
            ReportView.month => _Month(
              cash: widget.cash,
              expenses: widget.expenses,
              today: today,
              people: people,
              students: _students,
              onDay: (d) => setState(() {
                _view = ReportView.day;
                _day = d;
              }),
            ),
            ReportView.invoices => MoneyReportPage(money: widget.money),
          },
        ),
      ],
    );
  }
}

/// Who took the money, by name.
class _People {
  const _People({required this.me, required this.myName, required this.names});

  /// Whoever is signed in: "you" on the screen, the name in what is sent to others.
  final String me;
  final String myName;
  final Map<String, String> names;

  String of(String id) => id == me ? 'إنت' : named(id);

  String named(String id) =>
      id == me && myName.isNotEmpty ? myName : names[id] ?? 'مساعد';
}

/// The arrows over a day or a month.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.label,
    required this.labelKey,
    required this.onBack,
    required this.onNext,
  });

  final String label;
  final Key labelKey;
  final VoidCallback onBack;

  /// Null at today: nothing was taken tomorrow.
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      MdHeaderButton(
        key: const Key('cashPrev'),
        tooltip: 'اللي قبله',
        icon: Icons.chevron_left_rounded,
        onTap: onBack,
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              key: labelKey,
              style: MdType.titleL.copyWith(color: MdSection.money.on),
            ),
          ),
        ),
      ),
      Opacity(
        opacity: onNext == null ? 0.35 : 1,
        child: MdHeaderButton(
          key: const Key('cashNext'),
          tooltip: 'اللي بعده',
          icon: Icons.chevron_right_rounded,
          onTap: onNext,
        ),
      ),
    ],
  );
}

/// The colour of a method: on the bar and beside its name.
Color _methodColor(MdColors c, PaymentMethod m) => switch (m) {
  PaymentMethod.cash => c.ok,
  PaymentMethod.instapay => MdSection.exam.color,
  PaymentMethod.wallet => MdSection.message.color,
  _ => c.idle,
};

/// One sum with its dot and name.
class _Line extends StatelessWidget {
  const _Line(
    this.label,
    this.amount, {
    this.dot,
    this.strong = false,
    this.valueKey,
  });

  final String label;
  final String amount;
  final Color? dot;
  final bool strong;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(vertical: 4),
      child: Row(
        children: [
          if (dot != null) ...[
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            const SizedBox(width: 9),
          ],
          Expanded(
            child: Text(
              label,
              style: (strong ? MdType.titleM : MdType.body).copyWith(
                color: c.text,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            amount,
            key: valueKey,
            textDirection: TextDirection.rtl,
            style: (strong ? MdType.titleL : MdType.bodyStrong).copyWith(
              color: c.text,
            ),
          ),
        ],
      ),
    );
  }
}

/// What came in, by how it came.
class _Methods extends StatelessWidget {
  const _Methods(this.sums, {this.raised = false});

  final CashSums sums;
  final bool raised;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final by = sums.byMethod;
    return MdCard(
      raised: raised,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MdStackedBar(
            height: 16,
            segments: [
              for (final m in kCollectMethods)
                (value: by[m]?.piastres ?? 0, color: _methodColor(c, m)),
            ],
          ),
          const SizedBox(height: 10),
          if (by.isEmpty)
            Text(
              'مفيش دفعات.',
              style: MdType.body.copyWith(color: c.textMuted),
            ),
          for (final e in by.entries)
            _Line(
              paymentMethodAr(e.key),
              egp(e.value),
              dot: _methodColor(c, e.key),
              valueKey: Key('method:${e.key.wire}'),
            ),
        ],
      ),
    );
  }
}

/// Who took how much; nothing for a teacher who takes it all himself.
class _Collectors extends StatelessWidget {
  const _Collectors(this.sums, this.people);

  final CashSums sums;
  final _People people;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final by = sums.byPerson(people.me);
    if (by.isEmpty || by.length == 1 && by.keys.single == people.me) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: MdSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('مين حصّل', style: MdType.titleL.copyWith(color: c.text)),
          const SizedBox(height: MdSpace.s2),
          MdListGroup(
            children: [
              for (final e in by.entries)
                MdListRow(
                  key: Key('person:${e.key}'),
                  title: people.of(e.key),
                  subtitle: 'منهم كاش ${egp(e.value.cash)}',
                  leading: MdAvatar(
                    name: people.named(e.key),
                    color: MdSection.people.color,
                    size: 42,
                  ),
                  trailing: Text(
                    egp(e.value.all),
                    style: MdType.titleM.copyWith(color: c.text),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The stream of a span of days with the expenses in it.
class _Sums extends StatefulWidget {
  const _Sums({
    super.key,
    required this.cash,
    required this.expenses,
    required this.from,
    required this.to,
    required this.builder,
  });

  final CashAccess cash;
  final ExpensesAccess expenses;

  /// Days, both included, in one month.
  final String from;
  final String to;
  final Widget Function(
    BuildContext context,
    CashSums sums,
    List<ExpenseEntry> expenses,
  )
  builder;

  @override
  State<_Sums> createState() => _SumsState();
}

class _SumsState extends State<_Sums> {
  StreamSubscription<Object?>? _cashSub;
  StreamSubscription<Object?>? _expensesSub;
  List<CashEntry>? _entries;
  List<ExpenseEntry>? _spent;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    void fail(Object _) {
      if (mounted) setState(() => _failed = true);
    }

    _cashSub = widget.cash.watch(widget.from, widget.to).listen((l) {
      if (mounted) setState(() => _entries = l);
    }, onError: fail);
    _expensesSub = widget.expenses
        .watchMonth(widget.from.substring(0, 7))
        .listen((l) {
          if (!mounted) return;
          setState(
            () => _spent = [
              for (final e in l)
                if (e.row.date.compareTo(widget.from) >= 0 &&
                    e.row.date.compareTo(widget.to) <= 0)
                  e,
            ],
          );
        }, onError: fail);
  }

  @override
  void dispose() {
    _cashSub?.cancel();
    _expensesSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const Center(child: MdEmptyState(title: 'مقدرناش نحمّل الحسابات'));
    }
    final entries = _entries, spent = _spent;
    if (entries == null || spent == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return widget.builder(
      context,
      CashSums(entries, [for (final e in spent) e.row]),
      spent,
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.label,
    required this.amount,
    required this.note,
    super.key,
  });

  final String label;
  final Money amount;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final on = MdSection.money.on;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(label, style: MdType.bodyStrong.copyWith(color: on)),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: MdRollingText(
            egp(amount),
            smallUnit: true,
            style: MdType.hero.copyWith(color: on),
          ),
        ),
        if (note != null) Text(note!, style: MdType.bodyL.copyWith(color: on)),
      ],
    );
  }
}

class _Day extends StatefulWidget {
  const _Day({
    required this.cash,
    required this.expenses,
    required this.today,
    required this.date,
    required this.people,
    required this.students,
    required this.launch,
  });

  final CashAccess cash;
  final ExpensesAccess expenses;
  final String today;

  /// The day it opens on.
  final String date;
  final _People people;
  final Map<String, StudentRow> students;
  final LinkLauncher? launch;

  @override
  State<_Day> createState() => _DayState();
}

class _DayState extends State<_Day> {
  late String _date = widget.date;

  Future<void> _share(CashSums s) async {
    final text = daySummary(_date, s, {
      for (final id in s.byPerson(widget.people.me).keys)
        id: widget.people.named(id),
    }, widget.people.me);
    final messenger = ScaffoldMessenger.maybeOf(context);
    var ok = false;
    try {
      ok = await (widget.launch ?? launchExternal)(chatPickerUri(text));
    } on Object {
      ok = false;
    }
    if (!ok) {
      messenger?.showSnackBar(const SnackBar(content: Text('واتساب مافتحش.')));
    }
  }

  @override
  Widget build(BuildContext context) => _Sums(
    key: ValueKey('day:$_date'),
    cash: widget.cash,
    expenses: widget.expenses,
    from: _date,
    to: _date,
    builder: (context, s, _) {
      final c = MdColors.of(context);
      final wentOut = s.back.piastres > 0 || s.spent.piastres > 0;
      return ListView(
        padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
        children: [
          MdBand(
            section: MdSection.money,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
            overlap: _Methods(s, raised: true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Stepper(
                  label: _date == widget.today
                      ? 'النهارده، ${dayLabelAr(_date)}'
                      : dayLabelAr(_date),
                  labelKey: const Key('cashDay'),
                  onBack: () => setState(() => _date = addDays(_date, -1)),
                  onNext: _date.compareTo(widget.today) >= 0
                      ? null
                      : () => setState(() => _date = addDays(_date, 1)),
                ),
                _Hero(
                  key: const Key('cashTaken'),
                  label: 'اتحصّل',
                  amount: s.taken,
                  note: s.payers == 0 ? null : 'من ${studentsAr(s.payers)}',
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: MdSpace.s4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (wentOut) ...[
                  const SizedBox(height: MdSpace.s4),
                  MdCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Line('الكاش اللي اتحصّل', egp(s.cash)),
                        if (s.back.piastres > 0)
                          _Line('رجع للأهالي', '- ${egp(s.back)}'),
                        if (s.spent.piastres > 0)
                          _Line('مصروفات اليوم', '- ${egp(s.spent)}'),
                        Divider(color: c.hairline, height: 14),
                        _Line(
                          'الكاش اللي المفروض معاك',
                          egp(s.inHand),
                          strong: true,
                          valueKey: const Key('cashInHand'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: MdSpace.s4),
                Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: MdButton(
                        key: const Key('addExpense'),
                        label: 'ضيف مصروف',
                        icon: Icons.add,
                        kind: MdButtonKind.ghost,
                        expand: true,
                        onPressed: () => showExpenseSheet(
                          context,
                          expenses: widget.expenses,
                          today: widget.today,
                          date: _date,
                        ),
                      ),
                    ),
                    if (s.entries.isNotEmpty)
                      Expanded(
                        child: MdButton(
                          key: const Key('shareDay'),
                          label: 'ابعت الملخص',
                          icon: Icons.chat_outlined,
                          kind: MdButtonKind.ghost,
                          expand: true,
                          onPressed: () => _share(s),
                        ),
                      ),
                  ],
                ),
                _Collectors(s, widget.people),
                if (s.entries.isNotEmpty) ...[
                  const SizedBox(height: MdSpace.s4),
                  Text(
                    'الدفعات (${s.entries.length})',
                    style: MdType.titleL.copyWith(color: c.text),
                  ),
                  const SizedBox(height: MdSpace.s2),
                  MdListGroup(
                    children: [
                      for (final e in s.entries)
                        _Payment(e, widget.students[e.studentId]),
                    ],
                  ),
                ],
                _Undone(s, widget.people, widget.students),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _Payment extends StatelessWidget {
  const _Payment(this.entry, this.student);

  final CashEntry entry;
  final StudentRow? student;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final e = entry, s = student;
    return MdListRow(
      key: Key('payment:${e.id}'),
      title: s?.name ?? 'طالب مش موجود',
      subtitle: [
        if (e.back)
          'فلوس رجعت له'
        else ...[
          paymentMethodAr(e.method ?? PaymentMethod.cash),
          // Said only of a payment for another month than the one it was taken in.
          if (e.month != null && !e.date.startsWith(e.month!))
            'عن ${monthLabelAr(e.month!)}',
        ],
        timeLabelAr(e.time),
        if (e.pending) kPendingPaymentLabel,
      ].join('، '),
      trailing: Text(
        e.back ? '- ${egp(e.amount)}' : egp(e.amount),
        style: MdType.titleM.copyWith(color: e.back ? c.warn : c.text),
      ),
      onTap: s == null || s.deletedAt != null
          ? null
          : () => context.push('/students/${s.id}'),
    );
  }
}

/// Payments that were written and undone later, with who did each: a mistake put right, or something to ask about.
class _Undone extends StatelessWidget {
  const _Undone(this.sums, this.people, this.students, {this.withDay = false});

  final CashSums sums;
  final _People people;
  final Map<String, StudentRow> students;

  /// The list is of more than one day.
  final bool withDay;

  @override
  Widget build(BuildContext context) {
    final list = sums.undone;
    if (list.isEmpty) return const SizedBox.shrink();
    final c = MdColors.of(context);
    return Padding(
      key: const Key('undone'),
      padding: const EdgeInsetsDirectional.only(top: MdSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'اتلغى بعد ما اتسجّل',
            style: MdType.titleL.copyWith(color: c.text),
          ),
          Text(
            '${paymentsAr(list.length)}، ${egp(sums.undoneSum)}. مش محسوبة فوق.',
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s2),
          MdListGroup(
            children: [
              for (final e in list)
                MdListRow(
                  key: Key('undone:${e.id}'),
                  title: students[e.studentId]?.name ?? 'طالب مش موجود',
                  subtitle: [
                    if (withDay) dayLabelAr(e.date),
                    'التحصيل: ${people.of(e.actorId ?? people.me)}',
                    'الإلغاء: ${people.of(e.undoneBy ?? people.me)}',
                  ].join('، '),
                  trailing: Text(
                    egp(e.amount),
                    style: MdType.titleM.copyWith(
                      color: c.textMuted,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                  onTap: students[e.studentId] == null
                      ? null
                      : () => context.push('/students/${e.studentId}'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Month extends StatefulWidget {
  const _Month({
    required this.cash,
    required this.expenses,
    required this.today,
    required this.people,
    required this.students,
    required this.onDay,
  });

  final CashAccess cash;
  final ExpensesAccess expenses;
  final String today;
  final _People people;
  final Map<String, StudentRow> students;
  final void Function(String date) onDay;

  @override
  State<_Month> createState() => _MonthState();
}

class _MonthState extends State<_Month> {
  late String _month = widget.today.substring(0, 7);

  bool get _isNow => widget.today.startsWith(_month);

  /// A new expense of another month starts on its last day.
  String get _day =>
      _isNow ? widget.today : addDays('${shiftMonth(_month, 1)}-01', -1);

  @override
  Widget build(BuildContext context) => _Sums(
    key: ValueKey('month:$_month'),
    cash: widget.cash,
    expenses: widget.expenses,
    from: '$_month-01',
    to: '$_month-31',
    builder: (context, s, spent) {
      final c = MdColors.of(context);
      return ListView(
        padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
        children: [
          MdBand(
            section: MdSection.money,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
            overlap: MdCard(
              raised: true,
              child: Builder(
                builder: (context) {
                  final c = MdColors.of(context);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MdStackedBar(
                        height: 16,
                        segments: [
                          (
                            value: s.net.piastres > 0 ? s.net.piastres : 0,
                            color: c.ok,
                          ),
                          (value: s.back.piastres, color: c.cautionFill),
                          (value: s.spent.piastres, color: c.warnFill),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _Line(
                        'اتحصّل',
                        egp(s.taken),
                        valueKey: const Key('monthTaken'),
                      ),
                      if (s.back.piastres > 0)
                        _Line(
                          'رجع للأهالي',
                          '- ${egp(s.back)}',
                          dot: c.cautionFill,
                        ),
                      _Line(
                        'اتصرف',
                        s.spent.piastres == 0
                            ? egp(Money.zero)
                            : '- ${egp(s.spent)}',
                        dot: c.warnFill,
                        valueKey: const Key('monthSpent'),
                      ),
                      _Line('الصافي', egp(s.net), dot: c.ok, strong: true),
                    ],
                  );
                },
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Stepper(
                  label: monthLabelAr(_month),
                  labelKey: const Key('cashMonth'),
                  onBack: () => setState(() => _month = shiftMonth(_month, -1)),
                  onNext: _isNow
                      ? null
                      : () => setState(() => _month = shiftMonth(_month, 1)),
                ),
                _Hero(
                  key: const Key('monthNet'),
                  label: 'صافي الشهر',
                  amount: s.net,
                  note: null,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: MdSpace.s4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: MdSpace.s4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'المصروفات',
                        style: MdType.titleL.copyWith(color: c.text),
                      ),
                    ),
                    if (spent.isNotEmpty)
                      TextButton(
                        key: const Key('addExpense'),
                        onPressed: _add,
                        child: const Text('ضيف مصروف'),
                      ),
                  ],
                ),
                const SizedBox(height: MdSpace.s2),
                if (spent.isEmpty)
                  MdCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'سجّل الإيجار والمرتبات والطباعة، وهتعرف فاضل لك كام '
                          'آخر الشهر.',
                          style: MdType.body.copyWith(color: c.textMuted),
                        ),
                        const SizedBox(height: MdSpace.s3),
                        MdButton(
                          key: const Key('addExpense'),
                          label: 'ضيف مصروف',
                          icon: Icons.add,
                          kind: MdButtonKind.secondary,
                          expand: true,
                          onPressed: _add,
                        ),
                      ],
                    ),
                  )
                else
                  MdListGroup(
                    children: [for (final e in spent) _expense(context, e)],
                  ),
                if (_isNow)
                  _Again(
                    expenses: widget.expenses,
                    month: _month,
                    today: widget.today,
                    have: spent,
                  ),
                if (s.byMethod.isNotEmpty) ...[
                  const SizedBox(height: MdSpace.s4),
                  Text(
                    'اتحصّل إزاي',
                    style: MdType.titleL.copyWith(color: c.text),
                  ),
                  const SizedBox(height: MdSpace.s2),
                  _Methods(s),
                ],
                _Collectors(s, widget.people),
                if (s.byDay.isNotEmpty) ...[
                  const SizedBox(height: MdSpace.s4),
                  Text(
                    'يوم بيوم',
                    style: MdType.titleL.copyWith(color: c.text),
                  ),
                  const SizedBox(height: MdSpace.s2),
                  _Days(s.byDay, onOpen: widget.onDay),
                ],
                _Undone(s, widget.people, widget.students, withDay: true),
              ],
            ),
          ),
        ],
      );
    },
  );

  Future<void> _add() => showExpenseSheet(
    context,
    expenses: widget.expenses,
    today: widget.today,
    date: _day,
  );

  Widget _expense(BuildContext context, ExpenseEntry e) {
    final c = MdColors.of(context);
    final r = e.row;
    return MdListRow(
      key: Key('expense:${r.id}'),
      title: expenseLabelAr(r.category),
      subtitle: [dayLabelAr(r.date), ?r.note].join('، '),
      leading: MdIconTile(
        expenseIcon(r.category),
        section: MdSection.money,
        size: 44,
      ),
      trailing: Text(
        egp(r.amount),
        style: MdType.titleM.copyWith(color: c.text),
      ),
      onTap: () => showExpenseSheet(
        context,
        expenses: widget.expenses,
        today: widget.today,
        edit: r,
      ),
    );
  }
}

/// The days that brought money in, each as long as its share of the best one; a press opens the day.
class _Days extends StatelessWidget {
  const _Days(this.days, {required this.onOpen});

  final Map<String, Money> days;
  final void Function(String date) onOpen;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final most = days.values.fold(1, (m, v) => v.piastres > m ? v.piastres : m);
    return MdListGroup(
      children: [
        for (final MapEntry(key: date, value: sum) in days.entries)
          Material(
            type: MaterialType.transparency,
            child: Ink(
              color: c.surface,
              child: InkWell(
                key: Key('day:$date'),
                onTap: () => onOpen(date),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              dayLabelAr(date),
                              style: MdType.body.copyWith(color: c.text),
                            ),
                          ),
                          Text(
                            egp(sum),
                            style: MdType.bodyStrong.copyWith(color: c.text),
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      FractionallySizedBox(
                        widthFactor: sum.piastres / most,
                        alignment: AlignmentDirectional.centerStart,
                        child: Container(
                          height: 7,
                          decoration: BoxDecoration(
                            color: c.ok,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The rent and the salaries of last month that are not written yet this month: the same again in one tap.
class _Again extends StatelessWidget {
  const _Again({
    required this.expenses,
    required this.month,
    required this.today,
    required this.have,
  });

  final ExpensesAccess expenses;
  final String month;
  final String today;
  final List<ExpenseEntry> have;

  static String _what(ExpenseRow r) => '${r.category.wire}|${r.note ?? ''}';

  @override
  Widget build(BuildContext context) => StreamBuilder<List<ExpenseEntry>>(
    stream: expenses.watchMonth(shiftMonth(month, -1)),
    builder: (context, snap) {
      final c = MdColors.of(context);
      final written = {for (final e in have) _what(e.row)};
      final due = {
        for (final e in snap.data ?? const <ExpenseEntry>[])
          if (e.row.category == ExpenseCategory.rent ||
              e.row.category == ExpenseCategory.staff)
            if (!written.contains(_what(e.row))) _what(e.row): e.row,
      }.values.toList();
      if (due.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'زي الشهر اللي فات؟',
              style: MdType.bodyStrong.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in due)
                  MdButton(
                    key: Key('again:${r.id}'),
                    label:
                        '${r.note ?? expenseLabelAr(r.category)}، ${egp(r.amount)}',
                    icon: Icons.add,
                    kind: MdButtonKind.ghost,
                    dense: true,
                    onPressed: () => expenses.save(
                      date: today,
                      category: r.category,
                      amount: r.amount,
                      note: r.note,
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
