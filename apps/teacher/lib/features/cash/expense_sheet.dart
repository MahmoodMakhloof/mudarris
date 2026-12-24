import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/day_label.dart';
import '../../core/pick_sheets.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/expenses_repository.dart';
import '../../data/repos/money_repository.dart'
    show CollectInputError, parseAmountInput;
import '../money/money_labels.dart';
import 'cash_sums.dart';

IconData expenseIcon(ExpenseCategory c) => switch (c) {
  ExpenseCategory.rent => Icons.home_work_outlined,
  ExpenseCategory.staff => Icons.badge_outlined,
  ExpenseCategory.printing => Icons.print_outlined,
  ExpenseCategory.transport => Icons.directions_car_outlined,
  ExpenseCategory.other ||
  ExpenseCategory.unknown => Icons.shopping_bag_outlined,
};

/// Writes a new expense, or changes and deletes [edit]. [date] is the day it starts on.
Future<void> showExpenseSheet(
  BuildContext context, {
  required ExpensesAccess expenses,
  required String today,
  String? date,
  ExpenseRow? edit,
}) => showBandSheet<void>(
  context,
  (_) => _ExpenseSheet(
    expenses: expenses,
    today: today,
    date: edit?.date ?? date ?? today,
    edit: edit,
  ),
);

class _ExpenseSheet extends StatefulWidget {
  const _ExpenseSheet({
    required this.expenses,
    required this.today,
    required this.date,
    required this.edit,
  });

  final ExpensesAccess expenses;
  final String today;
  final String date;
  final ExpenseRow? edit;

  @override
  State<_ExpenseSheet> createState() => _ExpenseSheetState();
}

class _ExpenseSheetState extends State<_ExpenseSheet> {
  late final _amount = TextEditingController(
    text: widget.edit == null ? '' : plainAmount(widget.edit!.amount),
  );
  late final _note = TextEditingController(text: widget.edit?.note);
  late ExpenseCategory? _category = widget.edit?.category;
  late String _date = widget.date;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() write) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await write();
    } on CollectInputError catch (e) {
      error = e.message;
    } on Object {
      error = 'متحفظش. جرّب تاني.';
    }
    if (!mounted) return;
    if (error == null) return Navigator.of(context).pop();
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _save() => _run(
    () => widget.expenses.save(
      id: widget.edit?.id,
      date: _date,
      category: _category!,
      amount: parseAmountInput(_amount.text),
      note: _note.text,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final yesterday = addDays(widget.today, -1);
    final near = _date == widget.today || _date == yesterday;
    Widget day(
      String key,
      String label, {
      required bool on,
      required VoidCallback tap,
    }) => Expanded(
      child: PickCell(
        key: Key(key),
        label: label,
        section: MdSection.money,
        selected: on,
        onTap: tap,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BandSheetHead(
          title: widget.edit == null ? 'مصروف جديد' : 'تعديل المصروف',
          section: MdSection.money,
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: MdSpace.s3,
            children: [
              MdTextField(
                key: const Key('expenseAmount'),
                label: 'المبلغ',
                controller: _amount,
                error: _error,
                autofocus: widget.edit == null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textDirection: TextDirection.ltr,
                onChanged: (_) => setState(() => _error = null),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final x in kExpenseCategories)
                    MdChip(
                      key: Key('category:${x.wire}'),
                      label: expenseLabelAr(x),
                      selected: _category == x,
                      onTap: () => setState(() => _category = x),
                    ),
                ],
              ),
              Row(
                spacing: 8,
                children: [
                  day(
                    'expenseToday',
                    'النهارده',
                    on: _date == widget.today,
                    tap: () => setState(() => _date = widget.today),
                  ),
                  day(
                    'expenseYesterday',
                    'امبارح',
                    on: _date == yesterday,
                    tap: () => setState(() => _date = yesterday),
                  ),
                  day(
                    'expenseDay',
                    near ? 'يوم تاني' : shortDayAr(_date),
                    on: !near,
                    tap: () async {
                      final d = await pickDay(
                        context,
                        title: 'اتصرف إمتى؟',
                        initial: _date,
                        today: widget.today,
                        last: widget.today,
                        section: MdSection.money,
                      );
                      if (d != null && mounted) setState(() => _date = d);
                    },
                  ),
                ],
              ),
              MdTextField(
                key: const Key('expenseNote'),
                label: 'ملحوظة (اختياري)',
                hint: 'مثلًا: إيجار قاعة السنتر',
                controller: _note,
                maxLength: kMaxExpenseNote,
              ),
              MdButton(
                key: const Key('saveExpense'),
                label: 'احفظ',
                expand: true,
                loading: _busy,
                onPressed: _category == null || _amount.text.trim().isEmpty
                    ? null
                    : _save,
              ),
              if (widget.edit != null)
                MdButton(
                  key: const Key('deleteExpense'),
                  label: 'امسح المصروف ده',
                  kind: MdButtonKind.danger,
                  expand: true,
                  onPressed: () =>
                      _run(() => widget.expenses.delete(widget.edit!.id)),
                ),
              Text(
                'المصروفات بتتحسب عندك بس، ومحدش من الأهالي بيشوفها.',
                style: MdType.bodyS.copyWith(color: c.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
