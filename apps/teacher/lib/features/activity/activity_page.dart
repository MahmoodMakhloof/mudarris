import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../../core/time_label.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/staff_repository.dart';
import '../exams/exam_routes.dart' show examRoute;
import '../settings/settings_widgets.dart';
import '../staff/staff_routes.dart';
import 'activity_words.dart';

/// Where an entry leads, or null when there is nothing left to open.
String? activityRoute(ActivityEntry e) {
  final id = e.about?.id;
  if (id == null) return null;
  return switch (e.about!.kind) {
    'student' => '/students/$id',
    'group' => '/groups/$id',
    'exam' => examRoute(id),
    'staff' => staffEditRoute(id),
    _ => null,
  };
}

/// المزيد > مين عمل إيه: every payment undone, price changed, student deleted and so on, with who did it and when. The daily
/// work is on its own screens, so what is here is what a teacher asks about. Read from the server (online only); needs
/// `manage_employees`.
class WhoDidWhatPage extends StatelessWidget {
  const WhoDidWhatPage({
    super.key,
    required this.staff,
    required this.onOpen,
    this.profile,
    this.who,
    this.now,
  });

  final StaffAccess staff;

  /// Opens the student, group, exam or assistant an entry is about.
  final void Function(String route) onOpen;

  /// For the time zone and the names of the exemption reasons.
  final ProfileAccess? profile;

  /// The person to start with.
  final String? who;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) =>
      PermissionGate(perm: kStaffPermission, child: _Body(this));
}

class _Body extends StatefulWidget {
  const _Body(this.page);

  final WhoDidWhatPage page;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  late String? _who = widget.page.who;
  String? _topic;
  List<StaffMember> _people = const [];
  Map<String, String> _reasons = const {};
  String _zone = EgyptDefaults.timezone;

  List<ActivityEntry>? _items;
  String? _next;
  Object? _error;
  bool _loadingMore = false;

  /// Which request the screen is waiting for: a slow answer to an older filter is dropped.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _readPeople();
    _readProfile();
  }

  Future<void> _readPeople() async {
    try {
      final all = await widget.page.staff.list();
      if (mounted) setState(() => _people = all);
    } on Object {
      // Without the names there is no filter by person; the log itself says who.
    }
  }

  Future<void> _readProfile() async {
    final row = await widget.page.profile?.watch().first;
    if (row == null || !mounted) return;
    setState(() {
      _zone = row.timezone;
      _reasons = {for (final r in row.billing.exemptionReasons) r.key: r.label};
    });
  }

  Future<void> _load() async {
    final asked = ++_asked;
    setState(() {
      _error = null;
      _items = null;
      _next = null;
    });
    try {
      final page = await widget.page.staff.activity(actor: _who, topic: _topic);
      if (!mounted || asked != _asked) return;
      setState(() {
        _items = page.items;
        _next = page.next;
      });
    } on Object catch (e) {
      if (mounted && asked == _asked) setState(() => _error = e);
    }
  }

  Future<void> _more() async {
    final before = _next;
    if (before == null || _loadingMore) return;
    final asked = _asked;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.page.staff.activity(
        before: before,
        actor: _who,
        topic: _topic,
      );
      if (!mounted || asked != _asked) return;
      setState(() {
        _items = [...?_items, ...page.items];
        _next = page.next;
      });
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(_errorAr(e))));
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _pick({String? who, String? topic}) {
    if (who == _who && topic == _topic) return;
    _who = who;
    _topic = topic;
    _load();
  }

  static String _errorAr(Object e) => e is NetworkException
      ? 'الصفحة دي بتتحمّل من النت. اتأكد من الاتصال وجرّب تاني.'
      : 'مقدرناش نحمّلها دلوقتي. جرّب تاني بعد شوية.';

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.symmetric(vertical: MdSpace.s4),
      children: [
        if (_people.length > 1) ...[
          _Chips([
            MdChip(
              label: 'الكل',
              selected: _who == null,
              onTap: () => _pick(topic: _topic),
            ),
            for (final p in _people)
              MdChip(
                key: Key('who:${p.id}'),
                label: p.displayName,
                selected: _who == p.id,
                onTap: () => _pick(who: p.id, topic: _topic),
              ),
          ]),
          const SizedBox(height: MdSpace.s2),
        ],
        _Chips([
          MdChip(
            label: 'كل حاجة',
            selected: _topic == null,
            onTap: () => _pick(who: _who),
          ),
          for (final t in kActivityTopics.entries)
            MdChip(
              key: Key('topic:${t.key}'),
              label: t.value,
              selected: _topic == t.key,
              onTap: () => _pick(who: _who, topic: t.key),
            ),
        ]),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          child: _content(),
        ),
      ],
    ),
  );

  Widget _content() {
    final err = _error;
    if (err != null) {
      return MdEmptyState(
        key: const Key('activityError'),
        title: err is NetworkException ? 'مفيش اتصال' : 'حصلت مشكلة',
        body: _errorAr(err),
        action: MdButton(
          key: const Key('retry'),
          label: 'جرّب تاني',
          onPressed: _load,
        ),
      );
    }
    final items = _items;
    if (items == null) {
      return const Padding(
        padding: EdgeInsetsDirectional.only(top: 80),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (items.isEmpty) {
      return MdEmptyState(
        key: const Key('noActivity'),
        title: _who == null && _topic == null
            ? 'لسه مفيش حاجة هنا'
            : 'مفيش حاجة بالاختيار ده',
        body:
            'لو حد رجع في دفعة، أو غيّر سعر أو خصم، أو حذف طالب، هتلاقيه هنا باسمه ووقته.',
      );
    }
    final byDay = <String, List<(ActivityEntry, String)>>{};
    for (final e in items) {
      final at = DateTime.tryParse(e.at);
      if (at == null) continue;
      final t = tenantWallClock(_zone, at);
      String two(int n) => '$n'.padLeft(2, '0');
      (byDay['${t.year}-${two(t.month)}-${two(t.day)}'] ??= []).add((
        e,
        timeLabelAr('${two(t.hour)}:${two(t.minute)}'),
      ));
    }
    final today = tenantToday(_zone, now: widget.page.now?.call());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final day in byDay.entries) ...[
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 18, bottom: 10),
            child: SectionTitle(_dayAr(day.key, today)),
          ),
          MdListGroup(
            children: [for (final (e, time) in day.value) _row(e, time)],
          ),
        ],
        if (_next != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
            child: MdButton(
              key: const Key('activityMore'),
              label: 'اللي قبل كده',
              kind: MdButtonKind.secondary,
              loading: _loadingMore,
              onPressed: _more,
            ),
          ),
      ],
    );
  }

  static String _dayAr(String day, String today) => day == today
      ? 'النهارده'
      : day == addDays(today, -1)
      ? 'امبارح'
      : dayLabelAr(day);

  Widget _row(ActivityEntry e, String time) {
    final line = activityLine(e, reasons: _reasons);
    final who = e.actorName ?? '';
    final route = activityRoute(e);
    return MdListRow(
      key: Key('activity:${e.id}'),
      leading: MdIconTile(
        activityIcon(e),
        section: activitySection(e.topic),
        quiet: !undoes(e),
      ),
      title: activityTitle(e),
      subtitle: line.isEmpty ? null : line,
      subtitleLines: 4,
      by: who.isEmpty ? time : '$who، $time',
      trailing: route == null
          ? null
          : const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: route == null ? null : () => widget.page.onOpen(route),
    );
  }
}

/// One line of chips that scrolls to the edges of the screen.
class _Chips extends StatelessWidget {
  const _Chips(this.chips);

  final List<Widget> chips;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
    child: Row(
      children: [
        for (final (i, c) in chips.indexed) ...[
          if (i > 0) const SizedBox(width: MdSpace.s2),
          c,
        ],
      ],
    ),
  );
}
