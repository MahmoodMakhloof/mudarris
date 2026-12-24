import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import 'collect_payment_sheet.dart';
import 'invoice_actions.dart';
import 'invoices_ahead.dart';
import 'money_labels.dart';
import 'money_support.dart';
import 'receipt_share.dart';

enum UnpaidScope { all, overdue }

enum UnpaidSort { name, oldestDue, amountDue }

String _sortLabel(UnpaidSort s) => switch (s) {
  UnpaidSort.name => 'الاسم',
  UnpaidSort.oldestDue => 'الأقدم',
  UnpaidSort.amountDue => 'الأكبر',
};

/// Every open invoice with something still owed (after the device's own pending
/// payments), across months. Narrow by name, to the overdue ones, and sort. Needs
/// `view_invoices`; the collect button needs `collect_payments`.
class UnpaidPage extends StatefulWidget {
  const UnpaidPage({
    super.key,
    required this.money,
    required this.students,
    this.groups,
    this.profile,
    this.launch,
    this.onOpenConflicts,
    this.onOpenAdjustments,
    this.onRemindAll,
    this.onOpenRules,
  });

  /// Opens the billing rules, where the day of the invoices is (null, or without `manage_settings`: not offered).
  final VoidCallback? onOpenRules;

  /// Opens a reminder to everyone who owes (null, or without `send_whatsapp`: not offered).
  final VoidCallback? onRemindAll;
  final MoneyAccess money;
  final StudentsAccess students;

  /// For the usual price of a student nothing is billed for yet.
  final GroupsAccess? groups;
  final ProfileAccess? profile;
  final LinkLauncher? launch;

  /// Open the conflicts / proposed-adjustments pages (null hides the link).
  final VoidCallback? onOpenConflicts;
  final VoidCallback? onOpenAdjustments;

  @override
  State<UnpaidPage> createState() => _UnpaidPageState();
}

class _UnpaidPageState extends State<UnpaidPage> with FollowsBillDays {
  String _query = '';
  UnpaidScope _scope = UnpaidScope.all;
  UnpaidSort _sort = UnpaidSort.name;
  TeacherCopy? _copy;
  late final Stream<List<InvoiceView>> _stream = widget.money.watchInvoices(
    statuses: {InvoiceStatus.pending, InvoiceStatus.partial},
  );

  @override
  void initState() {
    super.initState();
    loadTeacherCopy(widget.profile).then((c) {
      if (mounted) setState(() => _copy = c);
    });
    followBillDays(widget.profile);
  }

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
    final canCollect = context.can(kCollectPayments);
    void collect(StudentRow s) => collectThisMonth(
      context,
      money: widget.money,
      student: s,
      groups: widget.groups,
      profile: widget.profile,
      copy: _copy,
      launch: widget.launch,
    );
    return StudentsById(
      students: widget.students,
      builder: (context, byId) => CreditsBuilder(
        money: widget.money,
        builder: (context, credits) => StreamBuilder<List<InvoiceView>>(
          stream: _stream,
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: MdEmptyState(title: 'مقدرناش نحمّل المتأخرات'),
              );
            }
            final all = snap.data;
            if (all == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final q = _query.trim();
            // Without a student there is nobody to bill.
            final ahead = byId.isEmpty
                ? null
                : days?.comesOn(days!.today.substring(0, 7));
            bool wanted(InvoiceView v) {
              final s = byId[v.row.studentId]?.student;
              return q.isEmpty || (s != null && studentMatches(s, q));
            }

            String nameOf(InvoiceView v) =>
                byId[v.row.studentId]?.student.name ?? '';
            final list = [
              for (final v in all)
                if (v.displayRemaining.piastres > 0 &&
                    (_scope == UnpaidScope.all || v.overdue) &&
                    wanted(v))
                  v,
            ];
            // Someone who owes nothing can still be paying: in advance, or before the month's invoice is out.
            final owing = {for (final v in list) v.row.studentId};
            final others = q.isEmpty || !canCollect
                ? const <StudentRow>[]
                : [
                    for (final e in byId.values)
                      if (!owing.contains(e.student.id) &&
                          studentMatches(e.student, q))
                        e.student,
                  ].take(20).toList();
            list.sort(switch (_sort) {
              UnpaidSort.name => (a, b) => nameOf(a).compareTo(nameOf(b)),
              UnpaidSort.oldestDue => (a, b) => a.row.dueOn.compareTo(
                b.row.dueOn,
              ),
              UnpaidSort.amountDue =>
                (a, b) => b.displayRemaining.piastres.compareTo(
                  a.displayRemaining.piastres,
                ),
            });
            var total = Money.zero;
            for (final v in list) {
              total = total + v.displayRemaining;
            }
            return ListView(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
              children: [
                MdBand(
                  section: MdSection.money,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Total(total: total, count: list.length),
                      _ReviewLinks(
                        money: widget.money,
                        onOpenConflicts: context.can(kViewPayments)
                            ? widget.onOpenConflicts
                            : null,
                        onOpenAdjustments: widget.onOpenAdjustments,
                      ),
                      if (widget.onRemindAll != null &&
                          list.isNotEmpty &&
                          context.can(kSendWhatsapp)) ...[
                        const SizedBox(height: MdSpace.s3),
                        MdButton(
                          key: const Key('remindAll'),
                          label: 'ذكّرهم كلهم على واتساب',
                          icon: Icons.chat_outlined,
                          expand: true,
                          onPressed: widget.onRemindAll,
                        ),
                      ],
                      const SizedBox(height: MdSpace.s4),
                      MdSearchField(
                        key: const Key('unpaidSearch'),
                        hint: 'مين بيدفع؟ الاسم أو الموبايل',
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ],
                  ),
                ),
                if (ahead != null && q.isEmpty && list.isNotEmpty)
                  InvoicesAhead(
                    key: const Key('invoicesAhead'),
                    comesOn: ahead,
                    onOpenRules: widget.onOpenRules,
                  ),
                const SizedBox(height: MdSpace.s3),
                MdChipBar(
                  children: [
                    MdChip(
                      key: const Key('scope:overdue'),
                      label: 'المتأخرة بس',
                      selected: _scope == UnpaidScope.overdue,
                      onTap: () => setState(
                        () => _scope = _scope == UnpaidScope.overdue
                            ? UnpaidScope.all
                            : UnpaidScope.overdue,
                      ),
                    ),
                    for (final s in UnpaidSort.values)
                      MdChip(
                        key: Key('sort:${s.name}'),
                        label: 'ترتيب: ${_sortLabel(s)}',
                        selected: _sort == s,
                        onTap: () => setState(() => _sort = s),
                      ),
                  ],
                ),
                const SizedBox(height: MdSpace.s3),
                if (list.isEmpty && others.isEmpty)
                  q.isEmpty && ahead != null
                      ? InvoicesAhead(
                          key: const Key('invoicesAhead'),
                          comesOn: ahead,
                          empty: true,
                          hint: 'لو طالب بيدفع دلوقتي، اكتب اسمه فوق.',
                          onOpenRules: widget.onOpenRules,
                        )
                      : q.isEmpty
                      ? const MdEmptyState(
                          icon: Icons.check_rounded,
                          title: 'محدش عليه فلوس',
                          body: 'لو طالب بيدفع دلوقتي، اكتب اسمه فوق.',
                        )
                      : const MdEmptyState(
                          icon: Icons.search_off_rounded,
                          title: 'مفيش طالب بالاسم ده',
                        ),
                for (final v in list)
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
                if (others.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: MdSpace.s4,
                    ),
                    child: MdListGroup(
                      children: [
                        for (final s in others)
                          MdListRow(
                            key: Key('collectFrom:${s.id}'),
                            title: s.name,
                            subtitle: 'مفيش عليه فلوس',
                            leading: MdAvatar(
                              name: s.name,
                              size: 44,
                              color: MdSection.money.color,
                            ),
                            trailing: MdButton(
                              label: 'تحصيل',
                              kind: MdButtonKind.secondary,
                              dense: true,
                              onPressed: () => collect(s),
                            ),
                            onTap: () => collect(s),
                          ),
                      ],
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

/// What is owed over every month, in figures on the band.
class _Total extends StatelessWidget {
  const _Total({required this.total, required this.count});

  final Money total;
  final int count;

  @override
  Widget build(BuildContext context) {
    final on = MdSection.money.on;
    return Column(
      key: const Key('unpaidTotal'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('إجمالي المتبقي', style: MdType.bodyStrong.copyWith(color: on)),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: MdRollingText(
                  egp(total),
                  smallUnit: true,
                  style: MdType.hero.copyWith(color: on),
                ),
              ),
            ),
            Text(invoicesAr(count), style: MdType.titleM.copyWith(color: on)),
          ],
        ),
      ],
    );
  }
}

/// Links to what needs the teacher's decision, with how many are open.
class _ReviewLinks extends StatelessWidget {
  const _ReviewLinks({
    required this.money,
    this.onOpenConflicts,
    this.onOpenAdjustments,
  });

  final MoneyAccess money;
  final VoidCallback? onOpenConflicts;
  final VoidCallback? onOpenAdjustments;

  @override
  Widget build(BuildContext context) {
    if (onOpenConflicts == null && onOpenAdjustments == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
      child: Wrap(
        spacing: MdSpace.s2,
        runSpacing: MdSpace.s2,
        children: [
          if (onOpenConflicts != null)
            StreamBuilder<List<MoneyConflictRow>>(
              stream: money.watchConflicts(),
              builder: (context, snap) => _Waiting(
                key: const Key('openConflicts'),
                label: 'دفعات للمراجعة',
                count: snap.data?.length ?? 0,
                tone: MdPillTone.warn,
                onTap: onOpenConflicts!,
              ),
            ),
          if (onOpenAdjustments != null)
            StreamBuilder<List<InvoiceAdjustmentRow>>(
              stream: money.watchAdjustments(),
              builder: (context, snap) => _Waiting(
                key: const Key('openAdjustments'),
                label: 'تعديلات مقترحة',
                count: snap.data?.length ?? 0,
                tone: MdPillTone.caution,
                onTap: onOpenAdjustments!,
              ),
            ),
        ],
      ),
    );
  }
}

/// Something waiting for the teacher's word; nothing at all when nothing waits.
class _Waiting extends StatelessWidget {
  const _Waiting({
    super.key,
    required this.label,
    required this.count,
    required this.tone,
    required this.onTap,
  });

  final String label;
  final int count;
  final MdPillTone tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => count == 0
      ? const SizedBox.shrink()
      : InkWell(
          borderRadius: BorderRadius.circular(MdRadius.pill),
          onTap: onTap,
          child: MdPill(label: '$label ($count)', tone: tone),
        );
}
