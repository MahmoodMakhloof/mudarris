import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/profile_repository.dart';
import 'profile_validation.dart';
import 'settings_widgets.dart';

String _hour(int h) => '${h.toString().padLeft(2, '0')}:00';

/// The daily summary (on/off and hour) and the quiet hours (both or none).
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

  Widget _hours(
    Key key,
    String label,
    int? value,
    ValueChanged<int?> onChanged, {
    required bool allowNone,
  }) => DropdownButtonFormField<int?>(
    key: key,
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    items: [
      if (allowNone) const DropdownMenuItem<int?>(value: null, child: Text('بدون')),
      for (var h = 0; h < 24; h++)
        DropdownMenuItem<int?>(value: h, child: Text(_hour(h))),
    ],
    onChanged: onChanged,
  );

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return FormList(
      children: [
        SwitchListTile(
          key: const Key('dailySummary'),
          contentPadding: EdgeInsetsDirectional.zero,
          title: const Text('ملخص يومي'),
          subtitle: const Text('إشعار آخر اليوم بملخص التحصيل والحضور'),
          value: _summary,
          onChanged: (v) => setState(() => _summary = v),
        ),
        if (_summary)
          _hours(
            const Key('summaryHour'),
            'ساعة الملخص',
            _summaryHour,
            (v) => setState(() => _summaryHour = v ?? _summaryHour),
            allowNone: false,
          ),
        const SectionTitle('ساعات الهدوء'),
        Text(
          'لا تصلك إشعارات في هذه الفترة.',
          style: MdType.bodyS.copyWith(color: c.textMuted),
        ),
        _hours(
          const Key('quietStart'),
          'من',
          _qStart,
          (v) => setState(() => _qStart = v),
          allowNone: true,
        ),
        _hours(
          const Key('quietEnd'),
          'إلى',
          _qEnd,
          (v) => setState(() => _qEnd = v),
          allowNone: true,
        ),
        if (_quietError != null)
          Text(_quietError!, style: MdType.bodyS.copyWith(color: c.warn)),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
      ],
    );
  }
}
