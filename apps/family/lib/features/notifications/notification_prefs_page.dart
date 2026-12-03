import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../shell/shell_cubit.dart';
import 'notification_prefs_cubit.dart';

/// `/notifications/prefs/:entryId`: finds the key, then shows its mute list.
class NotificationPrefsRoute extends StatefulWidget {
  const NotificationPrefsRoute({super.key, required this.entryId});
  final String entryId;

  @override
  State<NotificationPrefsRoute> createState() => _NotificationPrefsRouteState();
}

class _NotificationPrefsRouteState extends State<NotificationPrefsRoute> {
  // Only its scope re-check is used (this route sits outside the child shell).
  late final ShellCubit _shell = getIt<ShellCubit>();
  late final Future<KeyEntry?> _entry = getIt<KeyringStore>()
      .byId(widget.entryId)
      .then<KeyEntry?>((e) => e)
      .catchError((Object _) => null);

  @override
  void dispose() {
    _shell.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<KeyEntry?>(
    future: _entry,
    builder: (context, snap) {
      final e = snap.data;
      if (e == null) {
        return Scaffold(
          appBar: AppBar(title: const Text(prefsTitle)),
          body: snap.connectionState == ConnectionState.done
              ? const Center(child: Text(homeLoadFailed))
              : const Center(child: CircularProgressIndicator()),
        );
      }
      return NotificationPrefsPage(entry: e, recheckScope: _shell.recheckScope);
    },
  );
}

/// One key's notification toggles. A switch is ON when the kind is delivered;
/// turning it off adds the kind to `mutedKinds`.
class NotificationPrefsPage extends StatefulWidget {
  const NotificationPrefsPage({
    super.key,
    required this.entry,
    required this.recheckScope,
  });
  final KeyEntry entry;
  final Future<bool> Function(String entryId) recheckScope;

  @override
  State<NotificationPrefsPage> createState() => _NotificationPrefsPageState();
}

class _NotificationPrefsPageState extends State<NotificationPrefsPage> {
  late final NotificationPrefsCubit _cubit = NotificationPrefsCubit(
    reads: getIt<FamilyReadRepository>(),
    keyring: getIt<KeyringStore>(),
    api: getIt<FamilyApi>(),
    entry: widget.entry,
    recheckScope: widget.recheckScope,
  );

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final e = widget.entry;
    return Scaffold(
      appBar: AppBar(title: const Text(prefsTitle)),
      body: BlocBuilder<NotificationPrefsCubit, NotificationPrefsState>(
        bloc: _cubit,
        builder: (context, s) {
          if (!s.hasData) {
            return s.loaded && !s.refreshing && !s.rechecking
                ? Center(
                    child: MdEmptyState(
                      title: homeLoadFailed,
                      action: MdButton(
                        label: homeRetry,
                        onPressed: () => getIt<FamilyReadRepository>()
                            .refresh(
                              e.entryId,
                              notificationPrefsPath,
                              force: true,
                            )
                            .catchError((Object _) {}),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsetsDirectional.all(MdSpace.s4),
                    children: const [
                      KitSkeleton.box(height: 56),
                      SizedBox(height: MdSpace.s3),
                      KitSkeleton.box(height: 56),
                    ],
                  );
          }
          return ListView(
            padding: const EdgeInsetsDirectional.all(MdSpace.s4),
            children: [
              if (s.error != null)
                StaleBanner(s.fetchedAt, error: homeRefreshFailed),
              Text(
                '${e.studentName} · ${e.tenantName}',
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s1),
              Text(prefsHint, style: MdType.body.copyWith(color: c.textMuted)),
              if (s.saveFailed)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
                  child: Text(
                    prefsSaveFailed,
                    key: const Key('prefs-save-failed'),
                    style: MdType.body.copyWith(color: c.warn),
                  ),
                ),
              const SizedBox(height: MdSpace.s3),
              for (final k in s.available)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                  child: MdCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            notificationKindLabel(k.wire),
                            style: MdType.bodyStrong.copyWith(color: c.text),
                          ),
                        ),
                        Switch(
                          key: Key('pref-${k.wire}'),
                          value: !s.muted.contains(k),
                          onChanged: s.saving
                              ? null
                              : (on) => _cubit.toggle(k, muted: !on),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
