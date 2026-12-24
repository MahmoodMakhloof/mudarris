import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/count_label.dart';
import '../../core/pick_sheets.dart';
import 'profile_validation.dart';
import 'settings_widgets.dart';

/// First-run billing defaults (onboarding step 3).
abstract final class BillingDefaults {
  static const mode = BillingMode.monthly;
  static const billDay = kEarlyDay;
  static const halfMonthThreshold = 15;
  static const graceDays = 5;
  static const siblingDiscountPercent = 50;
}

/// The two usual bill days: the start of the month and its end.
const kEarlyDay = 1;
const kLateDay = 25;

/// Up to this bill day the month is collected at its start, and is late after the grace days; from then on it has until its end (the
/// server's EARLY_BILL_DAY).
bool collectsEarly(int billDay) => billDay <= 15;

const _rangeDay = 'من 1 لـ 28';
const _rangeGrace = 'من 0 لـ 27';
const _rangePercent = 'من 0 لـ 100، ورقمين بعد العلامة على الأكتر';

/// The state of the billing fields, shared by the billing page and onboarding.
class BillingForm extends ChangeNotifier {
  BillingForm({
    required this.mode,
    required int billDay,
    required int halfMonthThreshold,
    required int graceDays,
    required String siblingDiscountPercent,
  }) : billDay = NormalizingController.digits(text: '$billDay'),
       halfMonthThreshold = NormalizingController.digits(
         text: '$halfMonthThreshold',
       ),
       graceDays = NormalizingController.digits(text: '$graceDays'),
       siblingDiscountPercent = NormalizingController.money(
         text: siblingDiscountPercent,
       );

  factory BillingForm.defaults() => BillingForm(
    mode: BillingDefaults.mode,
    billDay: BillingDefaults.billDay,
    halfMonthThreshold: BillingDefaults.halfMonthThreshold,
    graceDays: BillingDefaults.graceDays,
    siblingDiscountPercent: '${BillingDefaults.siblingDiscountPercent}',
  );

  factory BillingForm.fromBilling(TeacherBilling b) => BillingForm(
    mode: b.mode == BillingMode.unknown ? BillingMode.monthly : b.mode,
    billDay: b.billDay,
    halfMonthThreshold: b.halfMonthThreshold,
    graceDays: b.graceDays,
    siblingDiscountPercent: _trimPercent(b.siblingDiscountPercent),
  );

  /// `12.50` -> `12.5`, `0.00` -> `0`.
  static String _trimPercent(String s) {
    final n = num.tryParse(s);
    return n == null ? s : '$n'.replaceFirst(RegExp(r'\.0$'), '');
  }

  BillingMode mode;
  final NormalizingController billDay;
  final NormalizingController halfMonthThreshold;
  final NormalizingController graceDays;
  final NormalizingController siblingDiscountPercent;

  String? billDayError;
  String? halfError;
  String? graceError;
  String? percentError;

  void setMode(BillingMode m) {
    mode = m;
    notifyListeners();
  }

  /// Whether the month is collected at its start; null while the bill day is not a day.
  bool? get early {
    final day = parseIntIn(billDay.text, 1, 28);
    return day == null ? null : collectsEarly(day);
  }

  /// A day of the teacher's own on that side of the month stays as he typed it.
  void setEarly(bool v) {
    if (early != v) billDay.text = '${v ? kEarlyDay : kLateDay}';
    billDayError = null;
    notifyListeners();
  }

  /// Validates every field like the server schema. On success the `profile.patch`
  /// fields (flat wire names, the percent as a number), otherwise null with the
  /// per-field errors set.
  Map<String, dynamic>? validate() {
    final day = parseIntIn(billDay.text, 1, 28);
    final half = parseIntIn(halfMonthThreshold.text, 1, 28);
    final grace = parseIntIn(graceDays.text, 0, 27);
    final pct = parsePercent(siblingDiscountPercent.text);
    billDayError = day == null ? _rangeDay : null;
    halfError = half == null ? _rangeDay : null;
    graceError = grace == null ? _rangeGrace : null;
    percentError = pct == null ? _rangePercent : null;
    notifyListeners();
    if (day == null || half == null || grace == null || pct == null) {
      return null;
    }
    return {
      'billingMode': mode.wire,
      'billDay': day,
      'halfMonthThreshold': half,
      'graceDays': grace,
      'siblingDiscountPercent': pct,
    };
  }

  @override
  void dispose() {
    billDay.dispose();
    halfMonthThreshold.dispose();
    graceDays.dispose();
    siblingDiscountPercent.dispose();
    super.dispose();
  }
}

/// By the month or by the class.
class BillingModeCells extends StatelessWidget {
  const BillingModeCells({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final BillingMode value;
  final ValueChanged<BillingMode> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    spacing: MdSpace.s2,
    children: [
      for (final (mode, label) in const [
        (BillingMode.monthly, 'بالشهر'),
        (BillingMode.perSession, 'بالحصة'),
      ])
        Expanded(
          child: PickCell(
            key: Key('billing:${mode.wire}'),
            label: label,
            section: MdSection.money,
            selected: value == mode,
            onTap: () => onChanged(mode),
          ),
        ),
    ],
  );
}

/// When he collects the month: at its start or at its end. It sets the bill day.
class CollectTimeCells extends StatelessWidget {
  const CollectTimeCells({super.key, required this.form});

  final BillingForm form;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([form, form.billDay]),
    builder: (context, _) => Row(
      spacing: MdSpace.s2,
      children: [
        for (final (early, label) in const [
          (true, 'أول الشهر'),
          (false, 'آخر الشهر'),
        ])
          Expanded(
            child: PickCell(
              key: Key(early ? 'collect:early' : 'collect:late'),
              label: label,
              section: MdSection.money,
              selected: form.early == early,
              onTap: () => form.setEarly(early),
            ),
          ),
      ],
    ),
  );
}

/// The billing fields of [form]. Under each number stands what it does, with the number in it.
class BillingFields extends StatelessWidget {
  const BillingFields({super.key, required this.form, this.withMode = true});

  final BillingForm form;

  /// False where the host asks for the mode itself.
  final bool withMode;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      form,
      form.billDay,
      form.halfMonthThreshold,
      form.graceDays,
      form.siblingDiscountPercent,
    ]),
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: MdSpace.s4,
      children: [
        if (withMode)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: MdSpace.s2,
            children: [
              const SectionTitle('بتحاسب إزاي؟'),
              BillingModeCells(value: form.mode, onChanged: form.setMode),
            ],
          ),
        if (withMode && form.mode == BillingMode.monthly)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: MdSpace.s2,
            children: [
              const SectionTitle('بتلم المصروفات إمتى؟'),
              CollectTimeCells(form: form),
            ],
          ),
        _Rule(
          fieldKey: const Key('billDay'),
          label: 'يوم الفاتورة',
          controller: form.billDay,
          error: form.billDayError,
          note: (v) => 'فاتورة الشهر بتنزل لوحدها يوم $v.',
        ),
        _Rule(
          fieldKey: const Key('halfMonthThreshold'),
          label: 'نص شهر من يوم كام؟',
          controller: form.halfMonthThreshold,
          error: form.halfError,
          note: (v) => 'الطالب اللي ينضم يوم $v أو بعده بيدفع نص الشهر.',
        ),
        _Rule(
          fieldKey: const Key('graceDays'),
          label: 'أيام السماح',
          controller: form.graceDays,
          error: form.graceError,
          note: (v) {
            final day = parseIntIn(form.billDay.text, 1, 28);
            final grace = parseIntIn(v, 0, 27);
            if (day != null && grace != null && collectsEarly(day)) {
              return 'الفاتورة بتبقى متأخرة بعد يوم ${day + grace} في الشهر.';
            }
            return v == '0'
                ? 'الفاتورة بتبقى متأخرة أول ما الشهر يخلص.'
                : 'الفاتورة بتبقى متأخرة بعد آخر الشهر بـ${daysAr(v)}.';
          },
        ),
        _Rule(
          fieldKey: const Key('siblingDiscountPercent'),
          label: 'خصم الإخوة (%)',
          controller: form.siblingDiscountPercent,
          error: form.percentError,
          note: (v) => 'لما تختار «خصم إخوة» لطالب، بيدفع أقل بـ$v%.',
        ),
      ],
    ),
  );
}

class _Rule extends StatelessWidget {
  const _Rule({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.error,
    required this.note,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final String? error;
  final String Function(String value) note;

  @override
  Widget build(BuildContext context) {
    final value = normalizeDigits(controller.text.trim());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MdTextField(
          key: fieldKey,
          label: label,
          controller: controller,
          error: error,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textDirection: TextDirection.ltr,
        ),
        if (error == null && value.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 6),
            child: Text(
              note(value),
              style: MdType.bodyS.copyWith(
                color: MdColors.of(context).textMuted,
              ),
            ),
          ),
      ],
    );
  }
}
