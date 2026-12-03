import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/groups_repository.dart' show kScheduleDays;
import '../groups/group_labels.dart' show kDayLabels;

/// A weekly schedule of up to 14 slots (a private student's own lessons).
/// Reports every change through [onChanged]; the owner keeps the list.
class ScheduleEditor extends StatefulWidget {
  const ScheduleEditor({
    super.key,
    required this.initial,
    required this.onChanged,
  });

  final List<ScheduleItem> initial;
  final void Function(List<ScheduleItem> items) onChanged;

  @override
  State<ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<ScheduleEditor> {
  late List<ScheduleItem> _items = List.of(widget.initial);
  final _time = TextEditingController();
  final _duration = TextEditingController(text: '60');
  String _day = kScheduleDays.first;
  String? _error;

  @override
  void dispose() {
    _time.dispose();
    _duration.dispose();
    super.dispose();
  }

  static String? _normalTime(String raw) {
    final m = RegExp(
      r'^(\d{1,2}):(\d{2})$',
    ).firstMatch(normalizeDigits(raw).trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    if (h > 23 || min > 59) return null;
    return '${h.toString().padLeft(2, '0')}:${m.group(2)}';
  }

  void _set(List<ScheduleItem> next) {
    setState(() => _items = next);
    widget.onChanged(next);
  }

  void _add() {
    final time = _normalTime(_time.text);
    final mins = int.tryParse(normalizeDigits(_duration.text).trim());
    if (time == null) {
      setState(() => _error = 'اكتب الوقت بصيغة 17:00');
      return;
    }
    if (mins == null || mins < 15 || mins > 480) {
      setState(() => _error = 'المدة من 15 إلى 480 دقيقة');
      return;
    }
    if (_items.length >= 14) {
      setState(() => _error = 'الحد الأقصى 14 موعدًا');
      return;
    }
    _error = null;
    _time.clear();
    _set([
      ..._items,
      ScheduleItem(day: _day, time: time, durationMinutes: mins),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _items.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${kDayLabels[_items[i].day]} ${_items[i].time}'),
            subtitle: Text('${_items[i].durationMinutes} دقيقة'),
            trailing: IconButton(
              key: Key('removePrivateSlot$i'),
              tooltip: 'حذف الموعد',
              icon: const Icon(Icons.close),
              onPressed: () => _set([..._items]..removeAt(i)),
            ),
          ),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final d in kScheduleDays)
              ChoiceChip(
                key: Key('privateDay:$d'),
                label: Text(kDayLabels[d]!),
                selected: _day == d,
                onSelected: (_) => setState(() => _day = d),
              ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: MdTextField(
                key: const Key('privateSlotTime'),
                label: 'الوقت (17:00)',
                controller: _time,
                keyboardType: TextInputType.datetime,
                textDirection: TextDirection.ltr,
              ),
            ),
            const SizedBox(width: MdSpace.s2),
            Expanded(
              child: MdTextField(
                key: const Key('privateSlotDuration'),
                label: 'المدة بالدقائق',
                controller: _duration,
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
            child: Text(
              _error!,
              key: const Key('privateSlotError'),
              style: MdType.caption.copyWith(color: c.warn),
            ),
          ),
        const SizedBox(height: MdSpace.s2),
        MdButton(
          key: const Key('addPrivateSlot'),
          label: 'إضافة موعد',
          kind: MdButtonKind.ghost,
          icon: Icons.add,
          onPressed: _add,
        ),
      ],
    );
  }
}
