import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/money_repository.dart';
import '../exams/result_labels.dart';
import '../money/collect_payment_sheet.dart';
import '../money/money_labels.dart';
import 'student_tabs.dart';

/// Under the coloured header: the two things done most for a student, then
/// three facts at a glance. Each part needs its own permission.
class StudentSummary extends StatelessWidget {
  const StudentSummary({super.key, required this.ctx, this.onMessage});

  final StudentTabContext ctx;

  /// Opens the WhatsApp sheet; null without the permission.
  final VoidCallback? onMessage;

  @override
  Widget build(BuildContext context) {
    final money = context.can('view_invoices') ? ctx.money : null;
    final canCollect = money != null && context.can('collect_payments');
    final facts = [
      if (ctx.attendance != null && context.can('view_attendance'))
        _AttendanceFact(attendance: ctx.attendance!, studentId: ctx.student.id),
      if (money != null) _MoneyFact(money: money, studentId: ctx.student.id),
      if (ctx.examResults != null && context.can('view_results'))
        _ExamFact(results: ctx.examResults!, studentId: ctx.student.id),
    ];
    return Column(
      children: [
        if (canCollect || onMessage != null)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 0),
            child: Row(
              children: [
                if (canCollect)
                  Expanded(
                    child: MdButton(
                      key: const Key('headerCollect'),
                      label: 'تحصيل دفعة',
                      icon: Icons.payments_outlined,
                      expand: true,
                      onPressed: () => _collect(context, money),
                    ),
                  ),
                if (canCollect && onMessage != null) const SizedBox(width: 10),
                if (onMessage != null)
                  Expanded(
                    child: MdButton(
                      key: const Key('whatsappStudent'),
                      label: 'واتساب',
                      icon: Icons.chat_outlined,
                      kind: MdButtonKind.ghost,
                      expand: true,
                      onPressed: onMessage,
                    ),
                  ),
              ],
            ),
          ),
        if (facts.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 14, 8, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final f in facts) Expanded(child: f)],
            ),
          ),
      ],
    );
  }

  Future<void> _collect(BuildContext context, MoneyAccess money) async {
    final month = (await money.today()).substring(0, 7);
    Money? remaining;
    try {
      final v = await money.invoices(studentId: ctx.student.id, month: month);
      if (v.isNotEmpty && !v.first.isPlaceholder) {
        remaining = v.first.displayRemaining;
      }
    } on Object {
      // Without the balance the amount is typed by hand.
    }
    if (!context.mounted) return;
    await runCollectFlow(
      context,
      money: money,
      student: ctx.student,
      month: month,
      remaining: remaining,
      copy: ctx.copy,
      launch: ctx.launch,
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.section,
    required this.label,
    required this.value,
    required this.note,
    this.noteColor,
  });

  final IconData icon;
  final MdSection section;
  final String label;
  final String value;
  final String note;
  final Color? noteColor;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Icon(icon, size: 17, color: c.section(section).$1),
              const SizedBox(width: 6),
              Text(label, style: MdType.caption.copyWith(color: c.textMuted)),
            ],
          ),
        ),
        const SizedBox(height: 1),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: MdType.titleM.copyWith(
              color: c.text,
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Text(
          note,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MdType.caption.copyWith(color: noteColor ?? c.textMuted),
        ),
      ],
    );
  }
}

class _AttendanceFact extends StatelessWidget {
  const _AttendanceFact({required this.attendance, required this.studentId});

  final AttendanceAccess attendance;
  final String studentId;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<AttendanceEntry>>(
    stream: attendance.watchStudent(studentId),
    builder: (context, snap) {
      final all = snap.data ?? const <AttendanceEntry>[];
      final came = all
          .where((e) => e.row.status != AttendanceStatus.absent)
          .length;
      return _Fact(
        icon: Icons.fact_check_outlined,
        section: MdSection.attendance,
        label: 'الحضور',
        value: all.isEmpty ? '—' : '$came من ${all.length}',
        note: all.isEmpty ? 'مفيش حصص لسه' : 'كل الحصص',
      );
    },
  );
}

class _MoneyFact extends StatelessWidget {
  const _MoneyFact({required this.money, required this.studentId});

  final MoneyAccess money;
  final String studentId;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return StreamBuilder<List<InvoiceView>>(
      stream: money.watchInvoices(studentId: studentId),
      builder: (context, snap) {
        var owed = Money.zero;
        var overdue = false;
        for (final v in snap.data ?? const <InvoiceView>[]) {
          if (v.row.status == InvoiceStatus.cancelled) continue;
          owed = owed + v.displayRemaining;
          overdue = overdue || v.overdue;
        }
        final clear = owed.piastres <= 0;
        return _Fact(
          icon: Icons.account_balance_wallet_outlined,
          section: MdSection.money,
          label: 'المتبقي',
          value: snap.data == null ? '—' : egp(owed),
          note: snap.data == null
              ? ''
              : clear
              ? 'مفيش مستحقات'
              : overdue
              ? 'متأخر'
              : 'مستحق',
          noteColor: clear ? c.ok : (overdue ? c.warn : c.caution),
        );
      },
    );
  }
}

class _ExamFact extends StatelessWidget {
  const _ExamFact({required this.results, required this.studentId});

  final ExamResultsAccess results;
  final String studentId;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<ResultEntry>>(
    stream: results.watchForStudent(studentId),
    builder: (context, snap) {
      final r = snap.data?.firstOrNull?.row;
      return _Fact(
        icon: Icons.quiz_outlined,
        section: MdSection.exam,
        label: 'آخر امتحان',
        value: r == null ? '—' : shortScore(r),
        note: r == null
            ? 'مفيش نتائج لسه'
            : r.rank == null
            ? percentShort(r)
            : 'الترتيب ${r.rank}',
      );
    },
  );
}
