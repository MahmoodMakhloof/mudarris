import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import 'profile_validation.dart';
import 'settings_widgets.dart';

/// First-run billing defaults (onboarding step 3).
abstract final class BillingDefaults {
  static const mode = BillingMode.monthly;
  static const billDay = 25;
  static const halfMonthThreshold = 15;
  static const graceDays = 5;
  static const siblingDiscountPercent = 50;
}

const _rangeDay = 'من 1 إلى 28';
const _rangeGrace = 'من 0 إلى 27';
const _rangePercent = 'من 0 إلى 100 وبحد أقصى رقمين بعد العلامة';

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

/// The billing fields of [form].
class BillingFields extends StatelessWidget {
  const BillingFields({super.key, required this.form});

  final BillingForm form;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: form,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('طريقة المحاسبة'),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s2,
          children: [
            ChoiceChip(
              label: const Text('شهري'),
              selected: form.mode == BillingMode.monthly,
              onSelected: (_) => form.setMode(BillingMode.monthly),
            ),
            ChoiceChip(
              label: const Text('بالحصة'),
              selected: form.mode == BillingMode.perSession,
              onSelected: (_) => form.setMode(BillingMode.perSession),
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s4),
        _field(
          const Key('billDay'),
          'يوم إصدار الفاتورة',
          form.billDay,
          form.billDayError,
        ),
        const SizedBox(height: MdSpace.s3),
        _field(
          const Key('halfMonthThreshold'),
          'من أي يوم يُحاسب نصف شهر',
          form.halfMonthThreshold,
          form.halfError,
        ),
        const SizedBox(height: MdSpace.s3),
        _field(
          const Key('graceDays'),
          'أيام السماح',
          form.graceDays,
          form.graceError,
        ),
        const SizedBox(height: MdSpace.s3),
        _field(
          const Key('siblingDiscountPercent'),
          'خصم الإخوة (%)',
          form.siblingDiscountPercent,
          form.percentError,
        ),
      ],
    ),
  );

  Widget _field(
    Key key,
    String label,
    NormalizingController c,
    String? error,
  ) => MdTextField(
    key: key,
    label: label,
    controller: c,
    error: error,
    keyboardType: c.keyboardType,
    textDirection: TextDirection.ltr,
  );
}
