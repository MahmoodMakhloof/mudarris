import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/pick_sheets.dart';
import '../../core/time_label.dart';
import '../../data/repos/groups_repository.dart' show kScheduleDays;
import 'group_labels.dart';

/// The most classes a week the server takes.
const kMaxWeekSlots = 14;

const _shortDays = {
  'saturday': 'سبت',
  'sunday': 'حد',
  'monday': 'اتنين',
  'tuesday': 'تلات',
  'wednesday': 'أربع',
  'thursday': 'خميس',
  'friday': 'جمعة',
};

/// The weekly classes of a group (or of a private student). The teacher taps the days: the first asks for the hour, and
/// every other day takes the same one until it is changed. There is nothing to type and no "add" to forget.
///
/// Reports every change through [onChanged]; the owner keeps the list.
class WeekSlots extends StatefulWidget {
  const WeekSlots({
    super.key,
    required this.initial,
    required this.onChanged,
    this.withPlace = true,
    this.section = MdSection.attendance,
  });

  final List<ScheduleItem> initial;
  final ValueChanged<List<ScheduleItem>> onChanged;

  /// Whether a class has a place of its own.
  final bool withPlace;
  final MdSection section;

  @override
  State<WeekSlots> createState() => _WeekSlotsState();
}

class _WeekSlotsState extends State<WeekSlots> {
  late List<ScheduleItem> _items = _sorted(widget.initial);

  static List<ScheduleItem> _sorted(List<ScheduleItem> items) =>
      [...items]..sort((a, b) {
        final day = kScheduleDays
            .indexOf(a.day)
            .compareTo(kScheduleDays.indexOf(b.day));
        return day != 0 ? day : a.time.compareTo(b.time);
      });

  void _set(List<ScheduleItem> next) {
    setState(() => _items = _sorted(next));
    widget.onChanged(_items);
  }

  Future<void> _toggle(String day) async {
    if (_items.any((i) => i.day == day)) {
      _set([
        for (final i in _items)
          if (i.day != day) i,
      ]);
      return;
    }
    if (_items.length >= kMaxWeekSlots) return;
    if (_items.isEmpty) return _ask(day);
    final like = _items.last;
    _set([
      ..._items,
      ScheduleItem(
        day: day,
        time: like.time,
        durationMinutes: like.durationMinutes,
        location: like.location,
      ),
    ]);
  }

  Future<void> _ask(String day, {ScheduleItem? edit}) async {
    final like = edit ?? _items.lastOrNull;
    final r = await showBandSheet<_SlotAnswer>(
      context,
      (_) => _SlotSheet(
        day: day,
        initial: like,
        isNew: edit == null,
        withPlace: widget.withPlace,
        section: widget.section,
        canRepeat: edit != null && _items.length < kMaxWeekSlots,
      ),
    );
    if (r == null || !mounted) return;
    final kept = [
      for (final i in _items)
        if (!identical(i, edit)) i,
    ];
    switch (r) {
      case _Saved(:final item):
        _set([...kept, item]);
      case _Removed():
        _set(kept);
      case _Repeat():
        await _ask(day);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final (i, d) in kScheduleDays.indexed) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                child: PickCell(
                  key: Key('slotDay:$d'),
                  label: _shortDays[d]!,
                  small: true,
                  section: widget.section,
                  selected: _items.any((x) => x.day == d),
                  onTap: () => _toggle(d),
                ),
              ),
            ],
          ],
        ),
        if (_items.isEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
            child: Text(
              'دوس على أيام الحصة.',
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
          )
        else ...[
          const SizedBox(height: MdSpace.s2),
          MdListGroup(
            children: [
              for (final (n, i) in _items.indexed)
                MdListRow(
                  key: Key('slot:$n'),
                  title: '${kDayLabels[i.day] ?? i.day} ${timeLabelAr(i.time)}',
                  subtitle: [
                    durationLabelAr(i.durationMinutes),
                    if ((i.location ?? '').isNotEmpty) i.location!,
                  ].join('، '),
                  trailing: const Icon(Icons.edit_outlined, size: 20),
                  onTap: () => _ask(i.day, edit: i),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

sealed class _SlotAnswer {
  const _SlotAnswer();
}

class _Saved extends _SlotAnswer {
  const _Saved(this.item);
  final ScheduleItem item;
}

class _Removed extends _SlotAnswer {
  const _Removed();
}

class _Repeat extends _SlotAnswer {
  const _Repeat();
}

/// One class: its hour, how long it takes, and where.
class _SlotSheet extends StatefulWidget {
  const _SlotSheet({
    required this.day,
    required this.initial,
    required this.isNew,
    required this.withPlace,
    required this.section,
    required this.canRepeat,
  });

  final String day;
  final ScheduleItem? initial;
  final bool isNew;
  final bool withPlace;
  final MdSection section;
  final bool canRepeat;

  @override
  State<_SlotSheet> createState() => _SlotSheetState();
}

class _SlotSheetState extends State<_SlotSheet> {
  late String? _time = widget.initial?.time;
  late int _minutes = widget.initial?.durationMinutes ?? 60;
  late final _place = TextEditingController(text: widget.initial?.location);

  @override
  void dispose() {
    _place.dispose();
    super.dispose();
  }

  void _save() {
    final place = _place.text.trim();
    Navigator.of(context).pop(
      _Saved(
        ScheduleItem(
          day: widget.day,
          time: _time!,
          durationMinutes: _minutes,
          location: place.isEmpty ? null : place,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final lengths = {60, 90, 120, 150, 180, _minutes}.toList()..sort();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BandSheetHead(
          title: 'حصة ${kDayLabels[widget.day] ?? widget.day}',
          section: widget.section,
          value: TimeFigure(_time),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TimeCells(
                value: _time,
                section: widget.section,
                onChanged: (t) => setState(() => _time = t),
              ),
              const SizedBox(height: MdSpace.s3),
              Text(
                'الحصة كام ساعة؟',
                style: MdType.bodyS.copyWith(
                  color: c.text,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                spacing: MdSpace.s2,
                children: [
                  for (final m in lengths)
                    Expanded(
                      child: PickCell(
                        key: Key('length:$m'),
                        label: hoursFigure(m),
                        semanticLabel: durationLabelAr(m),
                        section: widget.section,
                        selected: m == _minutes,
                        onTap: () => setState(() => _minutes = m),
                      ),
                    ),
                ],
              ),
              if (widget.withPlace) ...[
                const SizedBox(height: MdSpace.s3),
                MdTextField(
                  key: const Key('slotPlace'),
                  label: 'المكان (اختياري)',
                  controller: _place,
                  maxLength: 100,
                ),
              ],
              const SizedBox(height: MdSpace.s4),
              MdButton(
                key: const Key('saveSlot'),
                label: 'تمام',
                expand: true,
                onPressed: _time == null ? null : _save,
              ),
              if (!widget.isNew) ...[
                const SizedBox(height: MdSpace.s2),
                Row(
                  children: [
                    if (widget.canRepeat)
                      Expanded(
                        child: MdButton(
                          key: const Key('repeatSlot'),
                          label: 'حصة تانية نفس اليوم',
                          kind: MdButtonKind.ghost,
                          dense: true,
                          expand: true,
                          onPressed: () =>
                              Navigator.of(context).pop(const _Repeat()),
                        ),
                      ),
                    if (widget.canRepeat) const SizedBox(width: MdSpace.s2),
                    Expanded(
                      child: MdButton(
                        key: const Key('removeSlot'),
                        label: 'شيل الحصة دي',
                        kind: MdButtonKind.ghost,
                        dense: true,
                        expand: true,
                        onPressed: () =>
                            Navigator.of(context).pop(const _Removed()),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
