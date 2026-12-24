import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/pick_sheets.dart';
import '../../core/time_label.dart';
import '../../data/repos/profile_repository.dart';
import 'billing_form.dart' show collectsEarly;
import 'profile_validation.dart';
import 'settings_widgets.dart';

String _hour(int h) => timeLabelAr('${'$h'.padLeft(2, '0')}:00');

const kNotificationsRoute = '/more/settings/notifications';

/// What the quiet hours start from when they are turned on: ten at night to eight in the morning.
const _quietFrom = 22;
const _quietTo = 8;

/// How often, and to whom: from the day the invoices come out for who collects at the start of the month, two days before the end
/// of it for who collects then (docs/NOTIFICATIONS.md, "Fee reminders").
String feeRemindersAr(int billDay) {
  final first = collectsEarly(billDay)
      ? 'يوم $billDay في الشهر'
      : 'قبل آخر الشهر بيومين';
  return 'إشعار لولي الأمر في تطبيق العائلة: $first، وكل أسبوع لو اتأخر، لحد 4 مرات';
}

/// What the families are told by themselves, the fee reminders and the daily summary, and the quiet hours (both or none).
class NotificationsSettingsPage extends StatelessWidget {
  const NotificationsSettingsPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'الإشعارات',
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
  late bool _fees = widget.row.feeReminders;
  late bool _summary = widget.row.dailySummaryEnabled;
  late int _summaryHour = widget.row.dailySummaryHour;
  late int? _qStart = widget.row.quietHoursStart;
  late int? _qEnd = widget.row.quietHoursEnd;
  String? _quietError;
  bool _saving = false;

  Future<void> _save() async {
    final r = widget.row;
    final err = validateQuietHours(_qStart, _qEnd);
    setState(() => _quietError = err);
    if (err != null) return;
    final fields = <String, dynamic>{};
    if (_fees != r.feeReminders) fields['feeReminders'] = _fees;
    if (_summary != r.dailySummaryEnabled) fields['dailySummaryEnabled'] = _summary;
    if (_summaryHour != r.dailySummaryHour) fields['dailySummaryHour'] = _summaryHour;
    if (_qStart != r.quietHoursStart || _qEnd != r.quietHoursEnd) {
      // Always together, so the server's pair rule sees both.
      fields['quietHoursStart'] = _qStart;
      fields['quietHoursEnd'] = _qEnd;
    }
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

  Widget _hourField(
    String key,
    String label,
    int value,
    ValueChanged<int> onChanged,
  ) => MdPickField(
    key: Key(key),
    label: label,
    value: _hour(value),
    icon: Icons.schedule_rounded,
    onTap: () async {
      final h = await pickHour(context, title: label, initial: value);
      if (h != null && mounted) setState(() => onChanged(h));
    },
  );

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return FormList(
      children: [
        SwitchListTile(
          key: const Key('feeReminders'),
          contentPadding: EdgeInsetsDirectional.zero,
          title: const Text('تذكير بالمصروفات من غير ما تبعت'),
          subtitle: Text(feeRemindersAr(widget.row.billing.billDay)),
          value: _fees,
          onChanged: (v) => setState(() => _fees = v),
        ),
        SwitchListTile(
          key: const Key('dailySummary'),
          contentPadding: EdgeInsetsDirectional.zero,
          title: const Text('ملخص آخر اليوم للعيلة'),
          subtitle: const Text(
            'الحضور والواجب والدرجات في إشعار واحد لكل طالب كان عنده حصة',
          ),
          value: _summary,
          onChanged: (v) => setState(() => _summary = v),
        ),
        if (_summary)
          _hourField(
            'summaryHour',
            'ييجي الساعة كام؟',
            _summaryHour,
            (h) => _summaryHour = h,
          ),
        SwitchListTile(
          key: const Key('quietHours'),
          contentPadding: EdgeInsetsDirectional.zero,
          title: const Text('ساعات الهدوء'),
          subtitle: const Text('أي إشعار في الوقت ده بيستنى لحد ما يخلص'),
          value: _qStart != null,
          onChanged: (on) => setState(() {
            _qStart = on ? _quietFrom : null;
            _qEnd = on ? _quietTo : null;
          }),
        ),
        if (_qStart != null)
          Row(
            spacing: MdSpace.s3,
            children: [
              Expanded(
                child: _hourField(
                  'quietStart',
                  'من',
                  _qStart!,
                  (h) => _qStart = h,
                ),
              ),
              Expanded(
                child: _hourField(
                  'quietEnd',
                  'لحد',
                  _qEnd ?? _quietTo,
                  (h) => _qEnd = h,
                ),
              ),
            ],
          ),
        if (_quietError != null)
          Text(_quietError!, style: MdType.bodyS.copyWith(color: c.warn)),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
      ],
    );
  }
}
