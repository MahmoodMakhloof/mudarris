import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/teacher_theme.dart';
import '../../core/labels.dart';
import '../../data/child_groups.dart';
import '../../data/keyring_store.dart';
import '../shell/shell_cubit.dart';
import 'group_edit_sheet.dart';

/// The one-time «يرجى إعادة مسح الأكواد» notice (P4-15e).
class RecoveryNoticeBanner extends StatelessWidget {
  const RecoveryNoticeBanner({
    super.key,
    required this.visible,
    required this.onDismiss,
  });

  final ValueListenable<bool> visible;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: visible,
    builder: (context, show, _) {
      if (!show) return const SizedBox.shrink();
      final c = MdColors.of(context);
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          MdSpace.s4,
          MdSpace.s2,
          MdSpace.s4,
          0,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.warnSoft,
            borderRadius: BorderRadius.circular(MdRadius.md),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: MdSpace.s3,
              vertical: MdSpace.s2,
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: c.warn, size: 20),
                const SizedBox(width: MdSpace.s2),
                Expanded(
                  child: Text(
                    rescanCodesNotice,
                    style: MdType.body.copyWith(color: c.warn),
                  ),
                ),
                IconButton(
                  key: const Key('recovery-dismiss'),
                  tooltip: dismissLabel,
                  icon: Icon(Icons.close, color: c.warn, size: 20),
                  onPressed: onDismiss,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

String modeLabel(FamilyScope s) =>
    s == FamilyScope.parent ? modeParentLabel : modeStudentLabel;

TeacherBrand brandOrPlaceholder(ShellState s, KeyEntry e) =>
    s.brands[e.entryId] ??
    TeacherBrand.fromJson({
      'tenantId': e.tenantId,
      'displayName': e.tenantName,
    });

/// The header strip of the shell: the selected child and teacher; a tap opens
/// the top sheet. Renders the recovery notice above it while it is pending.
class ChildSwitcher extends StatelessWidget {
  const ChildSwitcher({super.key, this.notice, this.onDismissNotice});

  final ValueListenable<bool>? notice;
  final VoidCallback? onDismissNotice;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final state = context.watch<ShellCubit>().state;
    final g = state.group;
    final e = state.entry;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (notice != null)
          RecoveryNoticeBanner(
            visible: notice!,
            onDismiss: onDismissNotice ?? () {},
          ),
        if (g != null && e != null)
          InkWell(
            key: const Key('child-switcher-open'),
            onTap: () => showChildSwitcher(context),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: MdSpace.s4,
                vertical: MdSpace.s2,
              ),
              child: Row(
                children: [
                  MdAvatar(name: g.displayName, color: c.accent, size: 42),
                  const SizedBox(width: MdSpace.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          g.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MdType.titleM.copyWith(color: c.text),
                        ),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                e.tenantName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MdType.bodyS.copyWith(
                                  color: c.textMuted,
                                ),
                              ),
                            ),
                            const SizedBox(width: MdSpace.s2),
                            MdPill(
                              label: modeLabel(e.scope),
                              tone: MdPillTone.soft,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: MdSpace.s2),
                  Icon(Icons.expand_more, color: c.textMuted),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// One chip per teacher of the selected child, each in the teacher's colour;
/// nothing for a child with a single teacher.
class TeacherChips extends StatelessWidget {
  const TeacherChips({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ShellCubit>().state;
    final g = state.group;
    if (g == null || g.entries.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
      child: MdChipBar(
        children: [
          for (final e in g.entries)
            MdChip(
              key: Key('teacher-chip-${e.entryId}'),
              label: e.tenantName,
              color: teacherAccent(brandOrPlaceholder(state, e)).color,
              selected: e.entryId == state.entry?.entryId,
              onTap: () =>
                  context.read<ShellCubit>().selectEntry(g.groupId, e.entryId),
            ),
        ],
      ),
    );
  }
}

/// Opens the children list as a top sheet. It uses the root navigator, so the
/// sheet's own context pops it, never the shell's.
Future<void> showChildSwitcher(BuildContext context) {
  final cubit = context.read<ShellCubit>();
  final router = GoRouter.of(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: dismissLabel,
    barrierColor: MdColors.of(context).scrim,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (sheetContext, _, _) => BlocProvider.value(
      value: cubit,
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: _SwitcherSheet(router: router),
      ),
    ),
    transitionBuilder: (context, anim, _, child) => SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, -1),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

class _SwitcherSheet extends StatelessWidget {
  const _SwitcherSheet({required this.router});
  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final state = context.watch<ShellCubit>().state;
    return Material(
      color: c.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          bottom: Radius.circular(MdRadius.xl),
        ),
        side: BorderSide(color: c.hairline),
      ),
      child: SafeArea(
        bottom: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsetsDirectional.all(MdSpace.s4),
            children: [
              Text(switcherTitle, style: MdType.titleL.copyWith(color: c.text)),
              const SizedBox(height: MdSpace.s3),
              for (final g in state.groups)
                _ChildBlock(
                  group: g,
                  state: state,
                  onSelect: (entry) {
                    final cubit = context.read<ShellCubit>()
                      ..selectEntry(g.groupId, entry.entryId);
                    Navigator.of(context).pop();
                    router.go('/child/${cubit.state.selectedGroupId}');
                  },
                ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                label: switcherAddCode,
                kind: MdButtonKind.secondary,
                icon: Icons.add,
                expand: true,
                onPressed: () {
                  Navigator.of(context).pop();
                  router.push('/add-code');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChildBlock extends StatelessWidget {
  const _ChildBlock({
    required this.group,
    required this.state,
    required this.onSelect,
  });

  final ChildGroup group;
  final ShellState state;
  final ValueChanged<KeyEntry> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final current = state.selectedGroupId == group.groupId
        ? state.entry?.entryId
        : null;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  group.displayName,
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              IconButton(
                key: Key('group-edit-${group.groupId}'),
                tooltip: groupEditTooltip,
                icon: Icon(Icons.edit_outlined, color: c.textMuted),
                onPressed: () => showGroupEditSheet(
                  context,
                  context.read<ShellCubit>(),
                  group.groupId,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s2,
            children: [
              for (final e in group.entries)
                _EntryChip(
                  entry: e,
                  brand: brandOrPlaceholder(state, e),
                  selected: e.entryId == current,
                  onTap: () => onSelect(e),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EntryChip extends StatelessWidget {
  const _EntryChip({
    required this.entry,
    required this.brand,
    required this.selected,
    required this.onTap,
  });

  final KeyEntry entry;
  final TeacherBrand brand;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final hue = teacherAccent(brand);
    final fill = selected ? c.tint(hue.color) : c.surface;
    final ink = selected ? c.ink(hue.color) : c.text;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MdRadius.md),
          side: BorderSide(color: selected ? hue.color : c.hairline),
        ),
        child: InkWell(
          key: Key('entry-chip-${entry.entryId}'),
          borderRadius: BorderRadius.circular(MdRadius.md),
          onTap: onTap,
          // 48 dp tap target; the content stays centred in it.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Align(
              widthFactor: 1,
              alignment: AlignmentDirectional.center,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  MdSpace.s2,
                  MdSpace.s1,
                  MdSpace.s3,
                  MdSpace.s1,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TeacherAvatar(brand, size: 28),
                    const SizedBox(width: MdSpace.s2),
                    Text(
                      entry.tenantName,
                      style: MdType.bodyStrong.copyWith(color: ink),
                    ),
                    const SizedBox(width: MdSpace.s2),
                    Text(
                      modeLabel(entry.scope),
                      style: MdType.label.copyWith(color: ink),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
