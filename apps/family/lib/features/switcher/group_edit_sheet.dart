import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../shell/shell_cubit.dart';

/// Rename, merge and split for one child. Uses the root navigator and pops with
/// its own builder context.
Future<void> showGroupEditSheet(
  BuildContext context,
  ShellCubit cubit,
  String groupId,
) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: MdColors.of(context).surfaceRaised,
  barrierColor: MdColors.of(context).scrim,
  builder: (sheetContext) => _GroupEditSheet(
    cubit: cubit,
    groupId: groupId,
    close: () => Navigator.of(sheetContext).pop(),
  ),
);

class _GroupEditSheet extends StatefulWidget {
  const _GroupEditSheet({
    required this.cubit,
    required this.groupId,
    required this.close,
  });

  final ShellCubit cubit;
  final String groupId;
  final VoidCallback close;

  @override
  State<_GroupEditSheet> createState() => _GroupEditSheetState();
}

class _GroupEditSheetState extends State<_GroupEditSheet> {
  late final TextEditingController _name;

  @override
  void initState() {
    super.initState();
    final g = widget.cubit.state.groups
        .where((g) => g.groupId == widget.groupId)
        .firstOrNull;
    _name = TextEditingController(text: g?.displayName ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    await action();
    if (mounted) widget.close();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final state = widget.cubit.state;
    final group = state.groups
        .where((g) => g.groupId == widget.groupId)
        .firstOrNull;
    if (group == null) return const SizedBox.shrink();
    final others = state.groups.where((g) => g.groupId != group.groupId);
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: MdSpace.s4,
        end: MdSpace.s4,
        top: MdSpace.s4,
        bottom: MediaQuery.viewInsetsOf(context).bottom + MdSpace.s4,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(groupEditTitle, style: MdType.titleL.copyWith(color: c.text)),
            const SizedBox(height: MdSpace.s3),
            MdTextField(
              key: const Key('group-name-field'),
              label: groupNameLabel,
              controller: _name,
            ),
            const SizedBox(height: MdSpace.s3),
            MdButton(
              key: const Key('group-name-save'),
              label: groupSave,
              expand: true,
              onPressed: () =>
                  _run(() => widget.cubit.rename(group.groupId, _name.text)),
            ),
            if (others.isNotEmpty) ...[
              const SizedBox(height: MdSpace.s6),
              Text(
                groupMergeTitle,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s2),
              for (final o in others)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: MdListRow(
                    key: Key('merge-${o.groupId}'),
                    title: o.displayName,
                    subtitle: o.entries.map((e) => e.tenantName).join(' · '),
                    trailing: Icon(Icons.merge_type, color: c.textMuted),
                    onTap: () => _run(
                      () => widget.cubit.merge(group.groupId, o.groupId),
                    ),
                  ),
                ),
            ],
            if (group.entries.length > 1) ...[
              const SizedBox(height: MdSpace.s6),
              Text(
                groupSplitTitle,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s2),
              for (final e in group.entries)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: MdListRow(
                    key: Key('split-${e.entryId}'),
                    title: e.tenantName,
                    trailing: Icon(Icons.call_split, color: c.textMuted),
                    onTap: () => _run(() => widget.cubit.split(e.entryId)),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
