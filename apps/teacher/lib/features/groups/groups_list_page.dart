import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/students_repository.dart';
import 'group_labels.dart';
import 'week_timetable.dart';

/// The Groups tab: the list needs `view_groups`; adding and editing need
/// `edit_groups` (fails closed).
class GroupsListPage extends StatefulWidget {
  const GroupsListPage({
    super.key,
    required this.groups,
    this.classes,
    this.students,
  });

  final GroupsAccess groups;

  /// How many are in each group; null leaves it out.
  final StudentsAccess? students;

  /// Where each group stopped, and the week as it really is; null leaves both out.
  final ClassesAccess? classes;

  @override
  State<GroupsListPage> createState() => _GroupsListPageState();
}

class _GroupsListPageState extends State<GroupsListPage> {
  final _subs = <StreamSubscription<Object?>>[];
  String? _today;
  List<ClassDayEntry> _changes = const [];

  /// The last thing taught to each group.
  Map<String, String> _stopped = const {};

  /// The active students of each group; null until known.
  Map<String, int>? _counts;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  Future<void> _watch() async {
    final students = widget.students;
    if (students != null) {
      _subs.add(
        students.watchCounts().listen((m) {
          if (mounted) setState(() => _counts = m);
        }),
      );
    }
    final classes = widget.classes;
    if (classes == null) return;
    final today = await classes.today();
    if (!mounted) return;
    setState(() => _today = today);
    _subs
      ..add(
        // Five weeks back, for whoever turns the week.
        classes.watchChanges(addDays(today, -35)).listen((l) {
          if (mounted) setState(() => _changes = l);
        }),
      )
      ..add(
        classes.watchLogs(addDays(today, -60), today).listen((l) {
          if (!mounted) return;
          setState(() {
            _stopped = {
              // From the oldest on: the last class of a group is the one that stays.
              for (final e in l.reversed)
                if (e.row.topic != null) e.row.groupId: e.row.topic!,
            };
          });
        }),
      );
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewGroups)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف المجموعات.',
        ),
      );
    }
    final canEdit = context.can(kEditGroups);
    // Whoever may not see students has none on the phone, which is not the same as an empty group.
    final counts = context.can(kViewStudents) ? _counts : null;
    return Stack(
      children: [
        StreamBuilder<List<GroupEntry>>(
          stream: widget.groups.watchAll(),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: MdEmptyState(
                  title: 'مقدرناش نحمّل المجموعات',
                  body: 'جرّب تاني بعد شوية.',
                ),
              );
            }
            final list = snap.data;
            if (list == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (list.isEmpty) {
              return Center(
                child: MdEmptyState(
                  icon: Icons.layers_outlined,
                  title: 'لسه مفيش مجموعات',
                  body: canEdit ? 'ضيف أول مجموعة عشان تبدأ.' : null,
                  action: canEdit
                      ? MdButton(
                          label: 'مجموعة جديدة',
                          onPressed: () => context.push('/groups/new'),
                        )
                      : null,
                ),
              );
            }
            return ListView(
              padding: const EdgeInsetsDirectional.only(
                bottom: MdSpace.s16 * 2,
              ),
              children: [
                MdBand(
                  section: MdSection.attendance,
                  padding: EdgeInsetsDirectional.zero,
                  overlap: WeekTimetable(
                    groups: [
                      for (final e in list)
                        if (e.group.status == GroupStatus.active) e.group,
                    ],
                    changes: _changes,
                    today: _today,
                    onOpen: (g) => context.push('/groups/${g.id}'),
                  ),
                ),
                const SizedBox(height: MdSpace.s4),
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: MdSpace.s4,
                  ),
                  child: MdListGroup(
                    children: [
                      for (final e in list)
                        GroupTile(
                          entry: e,
                          stoppedAt: _stopped[e.group.id],
                          students: switch (counts) {
                            final m? => m[e.group.id] ?? 0,
                            null => null,
                          },
                          onTap: e.group.status == GroupStatus.active
                              ? () => context.push('/groups/${e.group.id}')
                              : null,
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        if (canEdit)
          PositionedDirectional(
            end: MdSpace.s4,
            bottom: MdSpace.s4,
            child: FloatingActionButton.extended(
              key: const Key('addGroup'),
              onPressed: () => context.push('/groups/new'),
              icon: const Icon(Icons.add),
              label: const Text('مجموعة جديدة'),
            ),
          ),
      ],
    );
  }
}

/// One group row: its grade on a tile in its colour, name, schedule, price,
/// state pills and how many students it has.
class GroupTile extends StatelessWidget {
  const GroupTile({
    super.key,
    required this.entry,
    this.stoppedAt,
    this.students,
    this.onTap,
  });

  final GroupEntry entry;

  /// Null when it is not known.
  final int? students;

  /// The last thing taught to it.
  final String? stoppedAt;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = entry.group;
    final c = MdColors.of(context);
    final hue = groupAccent(g.color, g.id);
    final archived = g.status == GroupStatus.archived;
    final price = g.billingMode == BillingMode.perSession
        ? g.pricePerSession
        : g.pricePerMonth;
    final unit = g.billingMode == BillingMode.perSession ? 'للحصة' : 'شهريًا';
    final parts = [
      if (g.schedule.isNotEmpty) scheduleSummary(g.schedule),
      if (price != null)
        '${price.display()} ${EgyptDefaults.currencyLabel} $unit',
    ];
    final pills = [
      if (g.isOnline) const MdPill(label: 'أونلاين', tone: MdPillTone.info),
      if (archived) const MdPill(label: 'متشالة'),
      if (entry.pending)
        const MdPill(label: 'لسه بيتزامن', tone: MdPillTone.caution),
    ];
    return MdListRow(
      title: g.name,
      subtitle: [
        parts.isEmpty
            ? EgyptDefaults.gradeSpoken(g.gradeYear)
            : parts.join('، '),
        if (stoppedAt != null) 'وقفنا عند: $stoppedAt',
      ].join('\n'),
      subtitleLines: stoppedAt == null ? 2 : 3,
      leading: MdColorTile(
        EgyptDefaults.gradeShort(g.gradeYear),
        color: archived ? c.idle : hue.color,
        on: archived ? c.text : hue.on,
        width: 50,
        height: 50,
      ),
      trailing: pills.isEmpty && students == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: MdSpace.s2,
              children: [
                if (pills.isNotEmpty)
                  Wrap(spacing: MdSpace.s1, children: pills),
                if (students case final n? when !archived)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$n', style: MdType.titleL.copyWith(color: c.text)),
                      Text(
                        g.maxStudents == null ? 'طالب' : 'من ${g.maxStudents}',
                        style: MdType.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
              ],
            ),
      onTap: onTap,
    );
  }
}
