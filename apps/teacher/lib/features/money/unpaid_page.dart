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
    this.profile,
    this.launch,
    this.onOpenConflicts,
    this.onOpenAdjustments,
  });

  final MoneyAccess money;
  final StudentsAccess students;
  final ProfileAccess? profile;
  final LinkLauncher? launch;

  /// Open the conflicts / proposed-adjustments pages (null hides the link).
  final VoidCallback? onOpenConflicts;
  final VoidCallback? onOpenAdjustments;

  @override
  State<UnpaidPage> createState() => _UnpaidPageState();
}

class _UnpaidPageState extends State<UnpaidPage> {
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
  }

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
    final canCollect = context.can(kCollectPayments);
    return StudentsById(
      students: widget.students,
      builder: (context, byId) => CreditsBuilder(
        money: widget.money,
        builder: (context, credits) => StreamBuilder<List<InvoiceView>>(
          stream: _stream,
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: MdEmptyState(title: 'تعذّر تحميل المتأخرات'),
              );
            }
            final all = snap.data;
            if (all == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final q = _query.trim();
            String nameOf(InvoiceView v) =>
                byId[v.row.studentId]?.student.name ?? '';
            final list = [
              for (final v in all)
                if (v.displayRemaining.piastres > 0 &&
                    (_scope == UnpaidScope.all || v.overdue) &&
                    (q.isEmpty || nameOf(v).contains(q)))
                  v,
            ];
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
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              children: [
                MdStatCard(
                  key: const Key('unpaidTotal'),
                  caption: 'إجمالي المتبقي',
                  value: egp(total),
                  footerStart: '${list.length} فاتورة',
                ),
                _ReviewLinks(
                  money: widget.money,
                  onOpenConflicts: context.can(kViewPayments)
                      ? widget.onOpenConflicts
                      : null,
                  onOpenAdjustments: widget.onOpenAdjustments,
                ),
                const SizedBox(height: MdSpace.s4),
                MdTextField(
                  key: const Key('unpaidSearch'),
                  label: 'بحث بالاسم',
                  onChanged: (v) => setState(() => _query = v),
                ),
                const SizedBox(height: MdSpace.s2),
                Wrap(
                  spacing: MdSpace.s2,
                  runSpacing: MdSpace.s2,
                  children: [
                    InkWell(
                      key: const Key('scope:overdue'),
                      borderRadius: BorderRadius.circular(MdRadius.pill),
                      onTap: () => setState(
                        () => _scope = _scope == UnpaidScope.overdue
                            ? UnpaidScope.all
                            : UnpaidScope.overdue,
                      ),
                      child: MdPill(
                        label: 'المتأخرة فقط',
                        tone: _scope == UnpaidScope.overdue
                            ? MdPillTone.gold
                            : MdPillTone.neutral,
                      ),
                    ),
                    for (final s in UnpaidSort.values)
                      InkWell(
                        key: Key('sort:${s.name}'),
                        borderRadius: BorderRadius.circular(MdRadius.pill),
                        onTap: () => setState(() => _sort = s),
                        child: MdPill(
                          label: 'ترتيب: ${_sortLabel(s)}',
                          tone: _sort == s
                              ? MdPillTone.goldOutline
                              : MdPillTone.neutral,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: MdSpace.s4),
                if (list.isEmpty) const MdEmptyState(title: 'لا توجد متأخرات'),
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
            );
          },
        ),
      ),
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
              builder: (context, snap) => InkWell(
                key: const Key('openConflicts'),
                borderRadius: BorderRadius.circular(MdRadius.pill),
                onTap: onOpenConflicts,
                child: MdPill(
                  label: 'التعارضات (${snap.data?.length ?? 0})',
                  tone: (snap.data?.isNotEmpty ?? false)
                      ? MdPillTone.warn
                      : MdPillTone.neutral,
                ),
              ),
            ),
          if (onOpenAdjustments != null)
            StreamBuilder<List<InvoiceAdjustmentRow>>(
              stream: money.watchAdjustments(),
              builder: (context, snap) => InkWell(
                key: const Key('openAdjustments'),
                borderRadius: BorderRadius.circular(MdRadius.pill),
                onTap: onOpenAdjustments,
                child: MdPill(
                  label: 'تعديلات مقترحة (${snap.data?.length ?? 0})',
                  tone: (snap.data?.isNotEmpty ?? false)
                      ? MdPillTone.gold
                      : MdPillTone.neutral,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
