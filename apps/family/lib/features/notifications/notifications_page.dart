import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/async_body.dart';
import '../../core/labels.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../../data/scope_recheck.dart';
import 'notification_links.dart';
import 'notifications_cubit.dart';

/// The section a notification belongs to, for its colour.
MdSection kindSection(FamilyNotificationKind k) => switch (k) {
  FamilyNotificationKind.attendancePresent => MdSection.attendance,
  FamilyNotificationKind.attendanceAbsent => MdSection.attendance,
  FamilyNotificationKind.homework => MdSection.homework,
  FamilyNotificationKind.homeworkSet => MdSection.homework,
  FamilyNotificationKind.classChange => MdSection.attendance,
  FamilyNotificationKind.paymentRecorded => MdSection.money,
  FamilyNotificationKind.invoiceExtra ||
  FamilyNotificationKind.feesDue => MdSection.money,
  FamilyNotificationKind.examResult => MdSection.exam,
  _ => MdSection.info,
};

IconData kindIcon(FamilyNotificationKind k) => switch (k) {
  FamilyNotificationKind.attendancePresent => Icons.event_available_outlined,
  FamilyNotificationKind.attendanceAbsent => Icons.event_busy_outlined,
  FamilyNotificationKind.homework => Icons.assignment_outlined,
  FamilyNotificationKind.homeworkSet => Icons.menu_book_outlined,
  FamilyNotificationKind.classChange => Icons.edit_calendar_outlined,
  FamilyNotificationKind.paymentRecorded =>
    Icons.account_balance_wallet_outlined,
  FamilyNotificationKind.invoiceExtra ||
  FamilyNotificationKind.feesDue => Icons.receipt_long_outlined,
  FamilyNotificationKind.examResult => Icons.quiz_outlined,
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
  // The shared scope service: a change reaches every live shell.
  late final ScopeRechecker _scope = getIt<ScopeRechecker>();
  late final NotificationsCubit _cubit = NotificationsCubit(
    reads: getIt<FamilyReadRepository>(),
    keyring: getIt<KeyringStore>(),
    api: getIt<FamilyApi>(),
    recheckScope: _scope.recheck,
  );

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  void _open(InboxItem item) {
    final link = notificationLink(item.n, item.entry, recheck: _scope.recheck);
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
                subtitle: Text('${k.tenantName}، ${_modeLabel(k.scope)}'),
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
      appBar: MdAppBar(
        title: shellNotifications,
        section: MdSection.message,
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
          final Widget? data;
          if (s.items.isNotEmpty) {
            data = ListView(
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
          } else if (s.loaded &&
              !s.refreshing &&
              !s.rechecking &&
              s.error == null) {
            // Loaded and genuinely empty (not a failure).
            data = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [MdEmptyState(title: inboxEmpty)],
            );
          } else {
            data = null;
          }
          return AsyncBody(
            data: data,
            loading: !s.loaded || s.refreshing || s.rechecking,
            skeletons: const [76, 76, 76],
            onRefresh: _cubit.refresh,
          );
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
            MdIconTile(
              kindIcon(n.kind),
              section: kindSection(n.kind),
              size: 40,
            ),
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
                        const MdPill(label: inboxNew, tone: MdPillTone.primary),
                      if (showKey) ...[
                        MdPill(label: item.entry.studentName),
                        MdPill(label: item.entry.tenantName),
                        // The same child can hold a parent key and a student
                        // key at one teacher: the mode tells the rows apart.
                        MdPill(
                          label: _modeLabel(item.entry.scope),
                          tone: MdPillTone.soft,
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
