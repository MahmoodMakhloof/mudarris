import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
import '../../data/child_groups.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../switcher/child_switcher.dart' show modeLabel;

/// `/settings/keys`: every stored key with child, teacher, scope and the date
/// it was added, and a confirmed "Remove". There is no server-side self-revoke
/// (the teacher revokes devices); removing is local plus a best-effort
/// push-token DELETE.
class KeysPage extends StatefulWidget {
  const KeysPage({super.key});

  @override
  State<KeysPage> createState() => _KeysPageState();
}

class _Row {
  const _Row(this.entry, this.child);
  final KeyEntry entry;
  final String child;
}

class _KeysPageState extends State<KeysPage> {
  List<_Row>? _rows;
  StreamSubscription<KeyDropped>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = getIt<FamilyReadRepository>().dropped.listen((_) => _load());
    _load();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final entries = await getIt<KeyringStore>().entries();
      final groups = await getIt<ChildGroups>().groups();
      final names = {
        for (final g in groups)
          for (final e in g.entries) e.entryId: g.displayName,
      };
      if (!mounted) return;
      setState(
        () => _rows = [
          for (final e in entries) _Row(e, names[e.entryId] ?? e.studentName),
        ],
      );
    } on Object {
      if (mounted) setState(() => _rows ??= const []);
    }
  }

  Future<void> _remove(KeyEntry e) async {
    final ok = await confirmKeyRemoval(context);
    if (ok != true || !mounted) return;
    try {
      await getIt<FamilyReadRepository>().removeKey(e.entryId);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text(keyRemoveFailed)));
      }
      return;
    }
    // The dropped event reloads the list; only the empty check is needed here.
    final left = await getIt<KeyringStore>().entries();
    if (!mounted) return;
    if (left.isEmpty) context.go('/welcome');
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: const Text(keysTitle)),
      body: rows == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              key: const Key('keys-list'),
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              children: [
                if (rows.isEmpty)
                  const MdEmptyState(title: keysEmpty)
                else
                  for (final r in rows)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        bottom: MdSpace.s3,
                      ),
                      child: MdCard(
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.child,
                                    style: MdType.titleM.copyWith(
                                      color: c.text,
                                    ),
                                  ),
                                  Text(
                                    r.entry.tenantName,
                                    style: MdType.body.copyWith(
                                      color: c.textMuted,
                                    ),
                                  ),
                                  const SizedBox(height: MdSpace.s2),
                                  Row(
                                    children: [
                                      MdPill(
                                        label: modeLabel(r.entry.scope),
                                        tone: MdPillTone.goldOutline,
                                      ),
                                      const SizedBox(width: MdSpace.s2),
                                      Text(
                                        arabicDate(r.entry.addedAt),
                                        key: Key('key-date-${r.entry.entryId}'),
                                        style: MdType.bodyS.copyWith(
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              key: Key('key-remove-${r.entry.entryId}'),
                              onPressed: () => _remove(r.entry),
                              child: Text(
                                keyRemove,
                                style: MdType.bodyStrong.copyWith(
                                  color: c.warn,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                const SizedBox(height: MdSpace.s2),
                Text(
                  lostPhoneHelp,
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              ],
            ),
    );
  }
}

/// The removal confirmation. A root-navigator dialog that closes with its own
/// builder context, never the page's (the page sits in a go_router shell).
Future<bool?> confirmKeyRemoval(BuildContext context) => showDialog<bool>(
  context: context,
  barrierColor: MdColors.of(context).scrim,
  builder: (dialogContext) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.all(MdSpace.s6),
    child: MdDialog(
      title: keyRemoveConfirmTitle,
      body: keyRemoveConfirmBody,
      actions: [
        MdButton(
          key: const Key('key-remove-cancel'),
          label: keyRemoveCancel,
          kind: MdButtonKind.ghost,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        MdButton(
          key: const Key('key-remove-confirm'),
          label: keyRemove,
          kind: MdButtonKind.danger,
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    ),
  ),
);
