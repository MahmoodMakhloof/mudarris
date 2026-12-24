import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_words.dart' show chatPickerUri;
import 'invoice_actions.dart' show kUsualExtras;
import 'money_labels.dart';
import 'money_support.dart';
import 'receipt_share.dart' show LinkLauncher, launchExternal;

/// الحسابات > مبلغ على مجموعة: a booklet, a book, a revision class, on the month of everybody in a group but the ones who did
/// not take it. Whoever has it already is left out, so a second press is no second charge. Needs `edit_invoices` (fail closed).
class GroupExtraPage extends StatefulWidget {
  const GroupExtraPage({
    super.key,
    required this.money,
    required this.groups,
    required this.students,
    required this.onDone,
    this.profile,
    this.groupId,
    this.launch,
  });

  final MoneyAccess money;
  final GroupsAccess groups;
  final StudentsAccess students;
  final ProfileAccess? profile;

  /// The group it opens on; the first one without it.
  final String? groupId;
  final VoidCallback onDone;
  final LinkLauncher? launch;

  @override
  State<GroupExtraPage> createState() => _GroupExtraPageState();
}

/// What was just added, to say it and to take it back.
typedef _Added = ({
  List<String> ids,
  String title,
  Money amount,
  String month,
  GroupRow group,
});

class _GroupExtraPageState extends State<GroupExtraPage> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  final _errors = <String, String>{};
  final _subs = <StreamSubscription<Object?>>[];
  StreamSubscription<Object?>? _monthSub;

  List<GroupRow> _groups = const [];
  List<StudentRow> _all = const [];
  Map<String, InvoiceView> _invoices = const {};
  String? _groupId;
  String? _month;

  /// Turned on or off by hand, over what the invoices say.
  final _picked = <String, bool>{};
  bool _busy = false;
  _Added? _added;

  @override
  void initState() {
    super.initState();
    _groupId = widget.groupId;
    widget.money.today().then((t) {
      if (mounted) _showMonth(t.substring(0, 7));
    });
    _subs.addAll([
      widget.groups.watchAll().listen((l) {
        if (!mounted) return;
        setState(() {
          _groups = [
            for (final e in l)
              if (e.group.status == GroupStatus.active) e.group,
          ];
          if (!_groups.any((g) => g.id == _groupId)) {
            _groupId = _groups.firstOrNull?.id;
          }
        });
      }),
      widget.students.watch(status: StudentStatus.active).listen((l) {
        if (mounted) setState(() => _all = [for (final e in l) e.student]);
      }),
    ]);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _monthSub?.cancel();
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _showMonth(String month) {
    _monthSub?.cancel();
    setState(() {
      _month = month;
      _invoices = const {};
      _picked.clear();
    });
    _monthSub = widget.money.watchInvoices(month: month).listen((l) {
      if (!mounted) return;
      setState(() => _invoices = {for (final v in l) v.row.studentId: v});
    });
  }

  GroupRow? get _group => _groups.where((g) => g.id == _groupId).firstOrNull;

  List<StudentRow> get _roster => [
    for (final s in _all)
      if (s.groupId == _groupId) s,
  ];

  /// Cancelled by hand: nothing is owed for the month, so nothing goes on it.
  bool _closed(StudentRow s) {
    final row = _invoices[s.id]?.row;
    return row?.status == InvoiceStatus.cancelled &&
        row?.cancelReason == CancelReason.manual;
  }

  /// The same thing, already on the month.
  InvoiceExtra? _has(StudentRow s) {
    final name = _title.text.trim();
    return _invoices[s.id]?.extras.where((x) => x.title == name).firstOrNull;
  }

  bool _on(StudentRow s) => !_closed(s) && (_picked[s.id] ?? _has(s) == null);

  Money? get _each {
    try {
      return parseAmountInput(_amount.text);
    } on CollectInputError {
      return null;
    }
  }

  /// What was put on other students this month, the latest first: the same booklet goes to the next group in one tap.
  List<InvoiceExtra> get _recent {
    final all = [for (final v in _invoices.values) ...v.extras]
      ..sort((a, b) => b.id.compareTo(a.id));
    final seen = <String>{};
    return [
      for (final x in all)
        if (seen.add(x.title)) x,
    ].take(4).toList();
  }

  Future<void> _save(List<StudentRow> to) async {
    final group = _group;
    if (_busy || group == null) return;
    setState(() {
      _busy = true;
      _errors.clear();
    });
    try {
      final ids = await widget.money.addExtra(
        studentIds: [for (final s in to) s.id],
        month: _month!,
        title: _title.text,
        amount: _amount.text,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _picked.clear();
        _added = (
          ids: ids,
          title: _title.text.trim(),
          amount: _each!,
          month: _month!,
          group: group,
        );
      });
    } on CollectInputError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errors[e.field] = e.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errors['amount'] = 'متحفظش. جرّب تاني.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!context.can(kEditInvoices)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تعدّل الفواتير.',
        ),
      );
    }
    final added = _added;
    if (added != null) {
      return _Done(
        added: added,
        money: widget.money,
        profile: widget.profile,
        launch: widget.launch,
        more: _groups.length > 1,
        onMore: () => setState(() => _added = null),
        onTakenBack: () => setState(() => _added = null),
        onDone: widget.onDone,
      );
    }
    if (_month == null) return const Center(child: CircularProgressIndicator());
    if (_groups.isEmpty) {
      return const Center(child: MdEmptyState(title: 'لسه مفيش مجموعات'));
    }
    final roster = _roster;
    final to = [
      for (final s in roster)
        if (_on(s)) s,
    ];
    return Column(
      children: [
        Expanded(child: _form(context, roster, to)),
        _bar(context, to),
      ],
    );
  }

  Widget _form(
    BuildContext context,
    List<StudentRow> roster,
    List<StudentRow> to,
  ) {
    final c = MdColors.of(context);
    final open = [
      for (final s in roster)
        if (!_closed(s)) s,
    ];
    final recent = _recent;
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.money,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 14),
          child: Row(
            children: [
              MdHeaderButton(
                key: const Key('extraPrevMonth'),
                tooltip: 'الشهر اللي قبله',
                icon: Icons.chevron_left_rounded,
                onTap: () => _showMonth(shiftMonth(_month!, -1)),
              ),
              Expanded(
                child: Text(
                  'على شهر ${monthLabelAr(_month!)}',
                  key: const Key('extraMonth'),
                  textAlign: TextAlign.center,
                  style: MdType.titleM.copyWith(color: MdSection.money.on),
                ),
              ),
              MdHeaderButton(
                key: const Key('extraNextMonth'),
                tooltip: 'الشهر اللي بعده',
                icon: Icons.chevron_right_rounded,
                onTap: () => _showMonth(shiftMonth(_month!, 1)),
              ),
            ],
          ),
        ),
        const SizedBox(height: MdSpace.s4),
        MdChipBar(
          children: [
            for (final g in _groups)
              MdChip(
                key: Key('group:${g.id}'),
                label: g.name,
                selected: g.id == _groupId,
                color: groupAccent(g.color, g.id).color,
                onTap: () => setState(() {
                  _groupId = g.id;
                  _picked.clear();
                }),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MdTextField(
                key: const Key('extraTitle'),
                label: 'هو إيه؟ (ولي الأمر هيقراها كده)',
                hint: 'مثلًا: ملزمة الباب التاني',
                controller: _title,
                error: _errors['title'],
                maxLength: kMaxExtraTitle,
                onChanged: (_) => setState(() {
                  _errors.remove('title');
                  _picked.clear();
                }),
              ),
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final x in recent)
                    MdChip(
                      key: Key('recent:${x.title}'),
                      label: '${x.title}، ${egp(x.amount)}',
                      selected: _title.text.trim() == x.title,
                      onTap: () => setState(() {
                        _title.text = x.title;
                        _amount.text = plainAmount(x.amount);
                        _errors.clear();
                        _picked.clear();
                      }),
                    ),
                  for (final name in kUsualExtras)
                    if (!recent.any((x) => x.title == name))
                      MdChip(
                        key: Key('usual:$name'),
                        label: name,
                        selected: _title.text.trim() == name,
                        onTap: () => setState(() {
                          _title.text = name;
                          _errors.remove('title');
                          _picked.clear();
                        }),
                      ),
                ],
              ),
              const SizedBox(height: MdSpace.s4),
              MdTextField(
                key: const Key('extraAmount'),
                label: 'على كل طالب (جنيه)',
                controller: _amount,
                error: _errors['amount'],
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textDirection: TextDirection.ltr,
                onChanged: (_) => setState(() => _errors.remove('amount')),
              ),
              const SizedBox(height: MdSpace.s4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'مين عليه؟ (${to.length} من ${roster.length})',
                      style: MdType.titleL.copyWith(color: c.text),
                    ),
                  ),
                  if (open.isNotEmpty)
                    TextButton(
                      key: const Key('extraAll'),
                      onPressed: () => setState(() {
                        final on = to.length < open.length;
                        for (final s in open) {
                          _picked[s.id] = on;
                        }
                      }),
                      child: Text(
                        to.length < open.length ? 'علّم الكل' : 'شيل الكل',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: MdSpace.s2),
              if (roster.isEmpty)
                const MdEmptyState(title: 'لسه مفيش طلاب في المجموعة')
              else
                MdListGroup(children: [for (final s in roster) _student(s)]),
            ],
          ),
        ),
      ],
    );
  }

  Widget _student(StudentRow s) {
    final closed = _closed(s), has = _has(s);
    final on = _on(s);
    void flip() => setState(() => _picked[s.id] = !on);
    return MdListRow(
      key: Key('extra:${s.id}'),
      title: s.name,
      subtitle: closed
          ? 'فاتورة الشهر ده ملغية'
          : has == null
          ? null
          : 'اتضاف عليه ${egp(has.amount)} قبل كده',
      leading: IgnorePointer(
        child: Checkbox(
          value: on,
          onChanged: closed ? null : (_) {},
          visualDensity: VisualDensity.compact,
        ),
      ),
      onTap: closed || _busy ? null : flip,
    );
  }

  /// The sum before it is done: a zero too many shows here.
  Widget _bar(BuildContext context, List<StudentRow> to) {
    final c = MdColors.of(context);
    final each = _each;
    final ready =
        each != null && to.isNotEmpty && _title.text.trim().isNotEmpty;
    return Material(
      color: c.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (each != null && to.isNotEmpty)
                Text(
                  '${egp(each)} على ${studentsAr(to.length)}، '
                  'المجموع ${egp(Money(each.piastres * to.length))}',
                  key: const Key('extraSum'),
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              MdButton(
                key: const Key('saveExtra'),
                label: to.isEmpty
                    ? 'ضيف المبلغ'
                    : 'ضيفه على ${studentsAr(to.length)}',
                expand: true,
                loading: _busy,
                onPressed: ready ? () => _save(to) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// It is on the invoices: tell the group's chat, go on to the next group, or take it back.
class _Done extends StatefulWidget {
  const _Done({
    required this.added,
    required this.money,
    required this.profile,
    required this.launch,
    required this.more,
    required this.onMore,
    required this.onTakenBack,
    required this.onDone,
  });

  final _Added added;
  final MoneyAccess money;
  final ProfileAccess? profile;
  final LinkLauncher? launch;

  /// There is another group.
  final bool more;
  final VoidCallback onMore;
  final VoidCallback onTakenBack;
  final VoidCallback onDone;

  @override
  State<_Done> createState() => _DoneState();
}

class _DoneState extends State<_Done> {
  bool _busy = false;

  Future<void> _tell() async {
    final a = widget.added;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final copy = await loadTeacherCopy(widget.profile);
    final text = [
      'السلام عليكم،',
      'اتضاف ${egp(a.amount)} على حساب ${monthLabelAr(a.month)}: ${a.title}.',
      if (copy != null) copy.titleWithName,
    ].join('\n');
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

  Future<void> _takeBack() async {
    final a = widget.added;
    final sure = await showMoneyConfirm(
      context,
      title: 'تشيله من الكل؟',
      body:
          '${a.title}، ${egp(a.amount)} هيتشال من حساب '
          '${studentsAr(a.ids.length)}.',
      confirmLabel: 'شيله',
      danger: true,
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      for (final id in a.ids) {
        await widget.money.removeExtra(id);
      }
    } on Object {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('ماتشالش من الكل. جرّب تاني.')),
      );
      return;
    }
    if (mounted) widget.onTakenBack();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final a = widget.added;
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 36, 20, 24),
      children: [
        const Center(child: MdSuccessCheck(size: 84)),
        const SizedBox(height: MdSpace.s4),
        Text(
          'اتضاف على ${studentsAr(a.ids.length)}',
          key: const Key('extraDone'),
          textAlign: TextAlign.center,
          style: MdType.headline.copyWith(color: c.text),
        ),
        const SizedBox(height: MdSpace.s2),
        Text(
          '${a.title}، ${egp(a.amount)} على كل طالب في ${a.group.name}، '
          'على حساب ${monthLabelAr(a.month)}.\n'
          'ولي الأمر اللي عنده التطبيق بيوصله إشعار بالمبلغ واسمه.',
          textAlign: TextAlign.center,
          style: MdType.body.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: MdSpace.s6),
        MdButton(
          key: const Key('extraTell'),
          label: 'قول للجروب على واتساب',
          icon: Icons.chat_outlined,
          expand: true,
          onPressed: _busy ? null : _tell,
        ),
        if (widget.more) ...[
          const SizedBox(height: 10),
          MdButton(
            key: const Key('extraMore'),
            label: 'ضيفه على مجموعة تانية',
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : widget.onMore,
          ),
        ],
        const SizedBox(height: 10),
        MdButton(
          key: const Key('extraFinish'),
          label: 'تمام',
          kind: MdButtonKind.ghost,
          expand: true,
          onPressed: _busy ? null : widget.onDone,
        ),
        const SizedBox(height: MdSpace.s4),
        Center(
          child: TextButton(
            key: const Key('extraTakeBack'),
            onPressed: _busy ? null : _takeBack,
            child: const Text('غلطت؟ شيله من الكل'),
          ),
        ),
      ],
    );
  }
}
