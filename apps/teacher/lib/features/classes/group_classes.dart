import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../core/time_label.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../money/money_labels.dart' show monthLabelAr;
import '../money/receipt_share.dart' show LinkLauncher;
import 'class_log.dart';
import 'class_plan.dart';
import 'class_words.dart';

/// All the classes of one group.
String groupClassesRoute(String groupId) => '/groups/$groupId/classes';

/// The days of one group with the time now, for whoever lists its classes.
class _Watched extends StatefulWidget {
  const _Watched({
    required this.classes,
    required this.groupId,
    required this.builder,
  });

  final ClassesAccess classes;
  final String groupId;
  final Widget Function(
    BuildContext context,
    List<ClassDayEntry> days,
    ({String date, int minute}) now,
  )
  builder;

  @override
  State<_Watched> createState() => _WatchedState();
}

class _WatchedState extends State<_Watched> with WidgetsBindingObserver {
  StreamSubscription<List<ClassDayEntry>>? _sub;
  List<ClassDayEntry>? _days;
  ({String date, int minute})? _now;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = widget.classes.watchGroup(widget.groupId).listen((days) {
      if (mounted) setState(() => _days = days);
    });
    _tell();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tell();
  }

  Future<void> _tell() async {
    final now = await widget.classes.now();
    if (mounted) setState(() => _now = now);
  }

  @override
  Widget build(BuildContext context) => _days == null || _now == null
      ? const SizedBox.shrink()
      : widget.builder(context, _days!, _now!);
}

/// On a group's page: its next class, the last one with something written, and the way to all of them.
class GroupClasses extends StatelessWidget {
  const GroupClasses({
    super.key,
    required this.classes,
    required this.groups,
    required this.group,
    this.bank,
    this.launch,
  });

  final ClassesAccess classes;
  final GroupsAccess groups;
  final GroupRow group;
  final QuestionBankAccess? bank;
  final LinkLauncher? launch;

  @override
  Widget build(BuildContext context) => _Watched(
    classes: classes,
    groupId: group.id,
    builder: (context, days, now) {
      final c = MdColors.of(context);
      final canPlan = context.can(kPlanClass);
      final coming = comingClasses(
        group,
        changesOf(days),
        today: now.date,
        minute: now.minute,
        days: 14,
      );
      final next = coming.where((x) => x.held != null).firstOrNull;
      final last = [
        for (final e in days)
          if (e.row.topic != null || e.row.homework != null) e.row,
      ].firstOrNull;
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'الحصص',
                    style: MdType.titleL.copyWith(color: c.text),
                  ),
                ),
                if (canPlan)
                  TextButton(
                    key: const Key('addClass'),
                    onPressed: () => addClass(
                      context,
                      classes: classes,
                      groups: groups,
                      group: group,
                      launch: launch,
                    ),
                    child: const Text('حصة زيادة'),
                  ),
              ],
            ),
            const SizedBox(height: MdSpace.s2),
            MdListGroup(
              children: [
                // Up to the next one that is held, so a cancelled one before it is not simply missing. A moved one says itself
                // what it is instead of.
                for (final x in coming)
                  if ((next == null || !_after(x, next)) &&
                      !(x.held == null && x.change?.plan == ClassPlan.moved))
                    ComingRow(
                      key: Key('coming:${x.date}:${x.time}'),
                      coming: x,
                      group: group,
                      isNext: x == next,
                      onTap: canPlan
                          ? () => changeClass(
                              context,
                              classes: classes,
                              groups: groups,
                              group: group,
                              date: x.change?.date ?? x.date,
                              time: x.time,
                              change: x.change,
                              launch: launch,
                            )
                          : null,
                    ),
                if (last != null)
                  WrittenRow(
                    key: const Key('lastWritten'),
                    day: last,
                    hue: groupAccent(group.color, group.id),
                    isLast: true,
                    onTap: context.can(kLogClass)
                        ? () => writeClassLog(
                            context,
                            classes: classes,
                            group: group,
                            date: last.date,
                            bank: bank,
                            launch: launch,
                          )
                        : null,
                  ),
                MdListRow(
                  key: const Key('allClasses'),
                  title: 'كل حصص المجموعة',
                  subtitle: 'المواعيد الجاية، واللي اتشرح والواجبات',
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(groupClassesRoute(group.id)),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );

  static bool _after(ComingClass a, ComingClass b) {
    final day = a.date.compareTo(b.date);
    return day != 0 ? day > 0 : a.time.compareTo(b.time) > 0;
  }
}

/// The day of the month on a tile in the group's colour.
Widget _dayTile(
  BuildContext context,
  String date,
  MdAccent hue, {
  bool off = false,
}) {
  final c = MdColors.of(context);
  return MdColorTile(
    '${int.parse(date.substring(8))}',
    color: off ? c.idle : hue.color,
    on: off ? c.text : hue.on,
    width: 46,
    height: 46,
  );
}

/// One class that is still to come.
class ComingRow extends StatelessWidget {
  const ComingRow({
    super.key,
    required this.coming,
    required this.group,
    this.isNext = false,
    this.onTap,
  });

  final ComingClass coming;
  final GroupRow group;
  final bool isNext;

  /// Changes it; null for somebody who may not.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final held = coming.held, change = coming.change;
    final place = held?.location;
    return MdListRow(
      title: isNext
          ? 'الجاية: ${dayLabelAr(coming.date)}'
          : dayLabelAr(coming.date),
      subtitle: held == null
          ? changeLineAr(change!)
          : [
              timeLabelAr(held.time),
              durationLabelAr(held.durationMinutes),
              if ((place ?? '').isNotEmpty) place!,
              if (change?.plan == ClassPlan.moved)
                'بدل ${dayLabelAr(change!.date)}',
            ].join('، '),
      leading: _dayTile(
        context,
        coming.date,
        groupAccent(group.color, group.id),
        off: held == null,
      ),
      trailing: change != null
          ? MdPill(
              label: held == null
                  ? 'مفيش حصة'
                  : change.plan == ClassPlan.extra
                  ? 'زيادة'
                  : 'اتنقلت',
              tone: held == null ? MdPillTone.neutral : MdPillTone.caution,
            )
          : onTap == null
          ? null
          : const Icon(Icons.edit_calendar_outlined, size: 20),
      onTap: onTap,
    );
  }
}

/// One class that was held: what was taught and the homework.
class WrittenRow extends StatelessWidget {
  const WrittenRow({
    super.key,
    required this.day,
    required this.hue,
    this.isLast = false,
    this.onTap,
  });

  final ClassDayRow day;
  final MdAccent hue;
  final bool isLast;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final homework = day.homework;
    return MdListRow(
      title: isLast
          ? 'وقفنا عند: ${day.topic ?? dayLabelAr(day.date)}'
          : day.topic ?? dayLabelAr(day.date),
      subtitle: [
        if (day.topic != null) dayLabelAr(day.date),
        if (homework != null) 'الواجب: $homework',
      ].join('\n'),
      subtitleLines: 4,
      leading: _dayTile(context, day.date, hue),
      trailing: onTap == null
          ? null
          : const Icon(Icons.edit_outlined, size: 20),
      onTap: onTap,
    );
  }
}

/// Every class of a group: the ones to come for a month, to change, and what was written about the ones that were held.
class GroupClassesPage extends StatelessWidget {
  const GroupClassesPage({
    super.key,
    required this.classes,
    required this.groups,
    required this.groupId,
    this.bank,
    this.launch,
  });

  final ClassesAccess classes;
  final GroupsAccess groups;
  final String groupId;
  final QuestionBankAccess? bank;
  final LinkLauncher? launch;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<GroupEntry>>(
    stream: groups.watchAll(),
    builder: (context, snap) {
      final g = [
        for (final e in snap.data ?? const <GroupEntry>[])
          if (e.group.id == groupId) e.group,
      ].firstOrNull;
      final hue = g == null ? MdAccent.cyan : groupAccent(g.color, g.id);
      final canPlan = g != null && context.can(kPlanClass);
      return Scaffold(
        appBar: MdAppBar(
          title: g == null ? 'الحصص' : 'حصص ${g.name}',
          color: hue.color,
          on: hue.on,
        ),
        floatingActionButton: !canPlan
            ? null
            : FloatingActionButton.extended(
                key: const Key('addClass'),
                onPressed: () => addClass(
                  context,
                  classes: classes,
                  groups: groups,
                  group: g,
                  launch: launch,
                ),
                icon: const Icon(Icons.add),
                label: const Text('حصة زيادة'),
              ),
        body: PermissionGate(
          perm: 'view_groups',
          child: g != null
              ? _Watched(
                  classes: classes,
                  groupId: g.id,
                  builder: (context, days, now) =>
                      _body(context, g, hue, days, now),
                )
              : snap.hasData || snap.hasError
              ? const Center(child: MdEmptyState(title: 'المجموعة مش موجودة'))
              : const Center(child: CircularProgressIndicator()),
        ),
      );
    },
  );

  Widget _body(
    BuildContext context,
    GroupRow g,
    MdAccent hue,
    List<ClassDayEntry> days,
    ({String date, int minute}) now,
  ) {
    final c = MdColors.of(context);
    final coming = comingClasses(
      g,
      changesOf(days),
      today: now.date,
      minute: now.minute,
    );
    final byMonth = <String, List<ClassDayRow>>{};
    for (final e in days) {
      if (e.row.topic == null && e.row.homework == null) continue;
      (byMonth[e.row.date.substring(0, 7)] ??= []).add(e.row);
    }
    Widget head(String text) => Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(0, 18, 0, 8),
      child: Text(text, style: MdType.titleL.copyWith(color: c.text)),
    );
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 96),
      children: [
        head('الجاية'),
        if (coming.isEmpty)
          MdCard(
            child: Text(
              'المجموعة من غير مواعيد في الأسبوع.',
              style: MdType.body.copyWith(color: c.textMuted),
            ),
          )
        else
          MdListGroup(
            children: [
              for (final x in coming)
                ComingRow(
                  key: Key('coming:${x.date}:${x.time}'),
                  coming: x,
                  group: g,
                  onTap: context.can(kPlanClass)
                      ? () => changeClass(
                          context,
                          classes: classes,
                          groups: groups,
                          group: g,
                          date: x.change?.date ?? x.date,
                          time: x.time,
                          change: x.change,
                          launch: launch,
                        )
                      : null,
                ),
            ],
          ),
        head('اللي اتشرح'),
        if (byMonth.isEmpty)
          MdCard(
            child: Text(
              'لسه مفيش حاجة مكتوبة. اكتب اللي اتشرح من صفحة الحضور بعد كل حصة، '
              'وهتلاقيه هنا بالترتيب.',
              style: MdType.body.copyWith(color: c.textMuted),
            ),
          )
        else
          for (final (i, e) in byMonth.entries.indexed) ...[
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(0, i == 0 ? 0 : 14, 0, 6),
              child: Text(
                monthLabelAr(e.key),
                style: MdType.bodyStrong.copyWith(color: c.textMuted),
              ),
            ),
            MdListGroup(
              children: [
                for (final r in e.value)
                  WrittenRow(
                    key: Key('written:${r.date}'),
                    day: r,
                    hue: hue,
                    onTap: context.can(kLogClass)
                        ? () => writeClassLog(
                            context,
                            classes: classes,
                            group: g,
                            date: r.date,
                            bank: bank,
                            launch: launch,
                          )
                        : null,
                  ),
              ],
            ),
          ],
      ],
    );
  }
}
