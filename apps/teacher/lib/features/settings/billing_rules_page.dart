import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/repos/profile_repository.dart';
import 'billing_form.dart';
import 'settings_widgets.dart';

/// `billingMode`, `billDay`, `halfMonthThreshold`, `graceDays` and
/// `siblingDiscountPercent`. Saves only what changed.
class BillingRulesPage extends StatelessWidget {
  const BillingRulesPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'قواعد الحساب والفواتير',
    child: ProfileLoader(
      profile: profile,
      builder: (context, row) => _Form(profile: profile, row: row),
    ),
  );
}

class _Form extends StatefulWidget {
  const _Form({required this.profile, required this.row});

  final ProfileAccess profile;
  final TeacherProfileRow row;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  late final BillingForm _form = BillingForm.fromBilling(widget.row.billing);
  bool _saving = false;

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final all = _form.validate();
    if (all == null) return;
    final b = widget.row.billing;
    final now = {
      'billingMode': b.mode == BillingMode.unknown ? 'monthly' : b.mode.wire,
      'billDay': b.billDay,
      'halfMonthThreshold': b.halfMonthThreshold,
      'graceDays': b.graceDays,
      'siblingDiscountPercent': num.tryParse(b.siblingDiscountPercent),
    };
    final fields = {
      for (final e in all.entries)
        if (e.value != now[e.key]) e.key: e.value,
    };
    if (fields.isEmpty) {
      noChangesFeedback(context);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.profile.patch(fields);
      if (mounted) savedFeedback(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FormList(
    children: [
      BillingFields(form: _form),
      SaveButton(onPressed: _saving ? null : _save, loading: _saving),
    ],
  );
}
