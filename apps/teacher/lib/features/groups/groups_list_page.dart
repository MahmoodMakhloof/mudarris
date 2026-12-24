import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/groups_repository.dart';
import 'group_labels.dart';
import 'week_timetable.dart';

/// The Groups tab: the list needs `view_groups`; adding and editing need
/// `edit_groups` (fails closed).
class GroupsListPage extends StatelessWidget {
  const GroupsListPage({super.key, required this.groups});

  final GroupsAccess groups;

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
    return Stack(
      children: [
        StreamBuilder<List<GroupEntry>>(
          stream: groups.watchAll(),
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

/// One group row: its grade on a tile in its colour, name, schedule, price and
/// state pills.
class GroupTile extends StatelessWidget {
  const GroupTile({super.key, required this.entry, this.onTap});

  final GroupEntry entry;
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
      subtitle: parts.isEmpty
          ? EgyptDefaults.gradeSpoken(g.gradeYear)
          : parts.join('، '),
      leading: MdColorTile(
        EgyptDefaults.gradeShort(g.gradeYear),
        color: archived ? c.idle : hue.color,
        on: archived ? c.text : hue.on,
        width: 50,
        height: 50,
      ),
      trailing: pills.isEmpty
          ? null
          : Wrap(spacing: MdSpace.s1, children: pills),
      onTap: onTap,
    );
  }
}
