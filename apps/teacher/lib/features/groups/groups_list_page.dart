import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/groups_repository.dart';
import 'group_labels.dart';

const kViewGroups = 'view_groups';
const kEditGroups = 'edit_groups';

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
          title: 'غير متاح',
          body: 'ليس لديك صلاحية عرض المجموعات.',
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
                  title: 'تعذّر تحميل المجموعات',
                  body: 'حاول مرة أخرى بعد قليل.',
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
                  title: 'لا توجد مجموعات بعد',
                  body: canEdit ? 'أضف أول مجموعة لتبدأ.' : null,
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
              padding: const EdgeInsetsDirectional.fromSTEB(
                MdSpace.s4,
                MdSpace.s4,
                MdSpace.s4,
                MdSpace.s16 * 2,
              ),
              children: [
                for (final e in list)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      bottom: MdSpace.s2,
                    ),
                    child: GroupTile(
                      entry: e,
                      onTap:
                          canEdit && e.group.status == GroupStatus.active
                              ? () => context.push('/groups/${e.group.id}')
                              : null,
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

/// One group row: colour dot, name, grade, schedule, price and state pills.
class GroupTile extends StatelessWidget {
  const GroupTile({super.key, required this.entry, this.onTap});

  final GroupEntry entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = entry.group;
    final c = MdColors.of(context);
    final dot = hexToColor(g.color) ?? c.hairline;
    final price = g.billingMode == BillingMode.perSession
        ? g.pricePerSession
        : g.pricePerMonth;
    final unit = g.billingMode == BillingMode.perSession ? 'للحصة' : 'شهريًا';
    final parts = [
      EgyptDefaults.grades[g.gradeYear] ?? g.gradeYear,
      if (g.schedule.isNotEmpty) scheduleSummary(g.schedule),
      if (price != null) '${price.display()} ${EgyptDefaults.currencyLabel} $unit',
    ];
    return MdListRow(
      title: g.name,
      subtitle: parts.join(' · '),
      leading: DecoratedBox(
        decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        child: const SizedBox.square(dimension: 14),
      ),
      trailing: Wrap(
        spacing: MdSpace.s1,
        children: [
          if (g.isOnline) const MdPill(label: 'أونلاين'),
          if (g.status == GroupStatus.archived)
            const MdPill(label: 'مؤرشفة'),
          if (entry.pending) const MdPill(label: 'قيد المزامنة', tone: MdPillTone.gold),
        ],
      ),
      onTap: onTap,
    );
  }
}
