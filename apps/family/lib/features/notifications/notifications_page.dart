import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../shell/shell_cubit.dart';
import 'notification_links.dart';
import 'notifications_cubit.dart';

IconData kindIcon(FamilyNotificationKind k) => switch (k) {
  FamilyNotificationKind.attendancePresent => Icons.event_available_outlined,
  FamilyNotificationKind.attendanceAbsent => Icons.event_busy_outlined,
  FamilyNotificationKind.homework => Icons.assignment_outlined,
  FamilyNotificationKind.paymentRecorded =>
    Icons.account_balance_wallet_outlined,
  FamilyNotificationKind.examResult => Icons.menu_book_outlined,
  FamilyNotificationKind.dailySummary => Icons.today_outlined,
  FamilyNotificationKind.unknown => Icons.notifications_none,
};

/// `/notifications`: the inbox of every key on this device, newest first.
/// Opening it marks each key seen (one request per key). A tap deep-links by
/// kind ([notificationLink]); a kind this app does not know stays here.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  // Only its scope re-check is used (the inbox sits outside the child shell).
  late final ShellCubit _shell = getIt<ShellCubit>();
  late final NotificationsCubit _cubit = NotificationsCubit(
    reads: getIt<FamilyReadRepository>(),
    keyring: getIt<KeyringStore>(),
    api: getIt<FamilyApi>(),
    recheckScope: _shell.recheckScope,
  );

  @override
  void dispose() {
    _cubit.close();
    _shell.close();
    super.dispose();
  }

  void _open(InboxItem item) {
    final link = notificationLink(
      item.n,
      item.entry,
      recheck: _shell.recheckScope,
    );
    // Already here: an unknown kind has nowhere else to go.
    if (link.location == inboxLocation) return;
    context.push(link.location, extra: link.extra);
  }

  Future<void> _openPrefs(List<KeyEntry> keys) async {
    if (keys.isEmpty) return;
    if (keys.length == 1) {
      context.push('/notifications/prefs/${keys.single.entryId}');
      return;
    }
    final picked = await showModalBottomSheet<KeyEntry>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              child: Text(
                inboxPickKey,
                style: MdType.bodyStrong.copyWith(
                  color: MdColors.of(sheet).text,
                ),
              ),
            ),
            for (final k in keys)
              ListTile(
                key: Key('prefs-key-${k.entryId}'),
                title: Text(k.studentName),
                subtitle: Text('${k.tenantName} · ${_modeLabel(k.scope)}'),
                // The sheet's own context pops the sheet.
                onTap: () => Navigator.of(sheet).pop(k),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      context.push('/notifications/prefs/${picked.entryId}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(shellNotifications),
        actions: [
          IconButton(
            key: const Key('open-prefs'),
            tooltip: inboxPrefsTooltip,
            icon: const Icon(Icons.tune),
            onPressed: () async =>
                _openPrefs(await getIt<KeyringStore>().entries()),
          ),
        ],
      ),
      body: BlocBuilder<NotificationsCubit, NotificationsState>(
        bloc: _cubit,
        builder: (context, s) {
          final Widget body;
          if (s.items.isNotEmpty) {
            body = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              children: [
                if (s.error != null)
                  StaleBanner(s.fetchedAt, error: homeRefreshFailed),
                for (final i in s.items)
                  _Tile(
                    key: ValueKey('${i.entry.entryId}/${i.n.id}'),
                    item: i,
                    showKey: s.keyCount > 1,
                    onTap: () => _open(i),
                  ),
                if (s.hasMore)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
                    child: MdButton(
                      label: inboxLoadMore,
                      onPressed: _cubit.loadMore,
                    ),
                  ),
              ],
            );
          } else if (!s.loaded || s.refreshing || s.rechecking) {
            body = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              children: const [
                KitSkeleton.box(height: 76),
                SizedBox(height: MdSpace.s3),
                KitSkeleton.box(height: 76),
                SizedBox(height: MdSpace.s3),
                KitSkeleton.box(height: 76),
              ],
            );
          } else if (s.error != null) {
            body = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                MdEmptyState(
                  title: homeLoadFailed,
                  action: MdButton(label: homeRetry, onPressed: _cubit.refresh),
                ),
              ],
            );
          } else {
            body = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [MdEmptyState(title: inboxEmpty)],
            );
          }
          return RefreshIndicator(onRefresh: _cubit.refresh, child: body);
        },
      ),
    );
  }
}

String _modeLabel(FamilyScope s) =>
    s == FamilyScope.parent ? modeParentLabel : modeStudentLabel;

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.item,
    required this.showKey,
    required this.onTap,
  });
  final InboxItem item;

  /// More than one key on the device: say whose notification it is.
  final bool showKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final n = item.n;
    final at = DateTime.tryParse(n.createdAt);
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
      child: MdCard(
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(kindIcon(n.kind), color: c.goldText),
            const SizedBox(width: MdSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    style: MdType.bodyStrong.copyWith(color: c.text),
                  ),
                  if (n.body.isNotEmpty)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        top: MdSpace.s1,
                      ),
                      child: Text(
                        n.body,
                        style: MdType.body.copyWith(color: c.textMuted),
                      ),
                    ),
                  const SizedBox(height: MdSpace.s2),
                  Wrap(
                    spacing: MdSpace.s2,
                    runSpacing: MdSpace.s1,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (item.fresh)
                        const MdPill(label: inboxNew, tone: MdPillTone.gold),
                      if (showKey) ...[
                        MdPill(label: item.entry.studentName),
                        MdPill(label: item.entry.tenantName),
                        // The same child can hold a parent key and a student
                        // key at one teacher: the mode tells the rows apart.
                        MdPill(
                          label: _modeLabel(item.entry.scope),
                          tone: MdPillTone.goldOutline,
                        ),
                      ],
                      if (at != null)
                        Text(
                          _age(at),
                          style: MdType.label.copyWith(color: c.textMuted),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _age(DateTime at) => StaleBanner.ageText(
  DateTime.now().toUtc().difference(at.toUtc()).inMinutes,
);
