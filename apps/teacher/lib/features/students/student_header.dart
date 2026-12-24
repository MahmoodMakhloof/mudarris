import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/money_repository.dart';
import '../exams/result_labels.dart';
import '../money/class_account.dart';
import '../money/collect_payment_sheet.dart';
import '../money/invoice_actions.dart' show CreditsBuilder;
import '../money/money_labels.dart';
import 'student_tabs.dart';

/// Under the coloured header: three facts at a glance as blocks of colour, then the two things done most for a
/// student. Each part needs its own permission.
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
      if (money != null) _MoneyFact(money: money, ctx: ctx),
      if (ctx.examResults != null && context.can('view_results'))
        _ExamFact(results: ctx.examResults!, studentId: ctx.student.id),
    ];
    return Column(
      children: [
        if (facts.isNotEmpty)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, f) in facts.indexed)
                  Expanded(
                    child: MdUnroll(
                      delay: Duration(milliseconds: 90 * i),
                      child: f,
                    ),
                  ),
              ],
            ),
          ),
        if (canCollect || onMessage != null)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 6),
            child: Row(
              children: [
                if (canCollect)
                  Expanded(
                    flex: 3,
                    child: MdButton(
                      key: const Key('headerCollect'),
                      label: 'تحصيل دفعة',
                      icon: Icons.payments_outlined,
                      expand: true,
                      onPressed: () => collectThisMonth(
                        context,
                        money: money,
                        student: ctx.student,
                        groups: ctx.groups,
                        profile: ctx.profile,
                        attendance: ctx.attendance,
                        copy: ctx.copy,
                        launch: ctx.launch,
                      ),
                    ),
                  ),
                if (canCollect && onMessage != null) const SizedBox(width: 10),
                if (onMessage != null)
                  Expanded(
                    flex: 2,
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
      ],
    );
  }
}

/// One fact as a block of its section's colour, side by side like the hours on the website.
class _Fact extends StatelessWidget {
  const _Fact({
    required this.section,
    required this.label,
    required this.value,
    required this.note,
  });

  final MdSection section;
  final String label;
  final String value;
  final String note;

  @override
  Widget build(BuildContext context) => MdStripBlock(
    MdStripItem(
      top: value,
      label: label,
      note: note,
      color: section.color,
      on: section.on,
    ),
  );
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
        section: MdSection.attendance,
        label: 'الحضور',
        value: all.isEmpty ? '—' : '$came من ${all.length}',
        note: all.isEmpty ? 'مفيش حصص لسه' : 'كل الحصص',
      );
    },
  );
}

class _MoneyFact extends StatelessWidget {
  const _MoneyFact({required this.money, required this.ctx});

  final MoneyAccess money;
  final StudentTabContext ctx;

  @override
  Widget build(BuildContext context) => ClassAccountBuilder(
    student: ctx.student,
    money: money,
    groups: ctx.groups,
    profile: ctx.profile,
    attendance: ctx.attendance,
    builder: (context, account) =>
        account == null ? _byMonth() : _byClass(account),
  );

  Widget _byClass(ClassAccount a) {
    final owes = a.owed.piastres > 0;
    return _Fact(
      section: MdSection.money,
      label: a.left > 0 ? 'مدفوع مقدم' : 'المتبقي',
      value: a.left > 0 ? a.leftFigure : egp(a.owed),
      note: owes
          ? 'مستحق'
          : a.left > 0
          ? 'بتتخصم لوحدها'
          : a.together > 1
          ? 'خلصت حصصه'
          : 'مفيش مستحقات',
    );
  }

  Widget _byMonth() => CreditsBuilder(
    money: money,
    builder: (context, credits) =>
        _months(credits[ctx.student.id] ?? Money.zero),
  );

  Widget _months(Money credit) {
    return StreamBuilder<List<InvoiceView>>(
      stream: money.watchInvoices(studentId: ctx.student.id),
      builder: (context, snap) {
        var owed = Money.zero;
        var overdue = false;
        for (final v in snap.data ?? const <InvoiceView>[]) {
          if (v.row.status == InvoiceStatus.cancelled) continue;
          owed = owed + v.displayRemaining;
          overdue = overdue || v.overdue;
        }
        final clear = owed.piastres <= 0;
        if (snap.data != null && clear && credit.piastres > 0) {
          return _Fact(
            section: MdSection.money,
            label: 'مدفوع مقدم',
            value: egp(credit),
            note: 'مفيش مستحقات',
          );
        }
        return _Fact(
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
        section: MdSection.exam,
        label: 'آخر امتحان',
        value: r == null ? '—' : shortScore(r),
        note: r == null
            ? 'مفيش نتايج لسه'
            : r.rank == null
            ? percentShort(r)
            : 'الترتيب ${r.rank}',
      );
    },
  );
}
