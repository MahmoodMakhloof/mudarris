import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/di.dart';
import '../../app/teacher_theme.dart';
import '../../core/labels.dart';
import '../../data/expired_keys.dart';
import '../../data/keyring_store.dart';
import '../../data/recovery_notice.dart';
import '../../l10n/gen/app_localizations.dart';
import '../month/month_deep_link.dart';
import '../notifications/unseen_totals.dart';
import '../switcher/child_switcher.dart';
import '../teacher/teacher_page.dart' show TeacherArgs;
import 'expired_key_banner.dart';
import 'shell_cubit.dart';

/// Builds the body of one tab for the selected entry. Later tasks supply the
/// real screens; the default is a placeholder.
typedef ShellTabBuilder =
    Widget Function(BuildContext context, ShellTab tab, KeyEntry entry);

String tabLabel(ShellTab t) => switch (t) {
  ShellTab.home => tabHome,
  ShellTab.attendance => tabAttendance,
  ShellTab.homework => tabHomework,
  ShellTab.accounts => tabAccounts,
  ShellTab.exams => tabExams,
  ShellTab.examNow => tabExamNow,
};

IconData tabIcon(ShellTab t) => switch (t) {
  ShellTab.home => Icons.home_outlined,
  ShellTab.attendance => Icons.fact_check_outlined,
  ShellTab.homework => Icons.assignment_outlined,
  ShellTab.accounts => Icons.account_balance_wallet_outlined,
  ShellTab.exams => Icons.quiz_outlined,
  ShellTab.examNow => Icons.bolt_outlined,
};

/// `/child/:groupId`: the selected child, the mode of the selected entry, and
/// that teacher's accent applied to everything inside.
class ChildShell extends StatefulWidget {
  const ChildShell({
    super.key,
    required this.groupId,
    this.tabBuilder,
    this.initialTab = ShellTab.home,
    this.initialEntryId,
    this.initialMonth,
  });

  final String groupId;

  /// The tab shown first. A tab the selected entry's mode does not offer falls
  /// back to home (fail closed).
  final ShellTab initialTab;

  /// The key a notification came from: selected first when it is in this
  /// child's group (else the default entry stays).
  final String? initialEntryId;

  /// The month the first month tab opens on (a notification deep link).
  final String? initialMonth;
  final ShellTabBuilder? tabBuilder;

  @override
  State<ChildShell> createState() => _ChildShellState();
}

class _ChildShellState extends State<ChildShell> {
  late final ShellCubit _cubit = getIt<ShellCubit>();
  late ShellTab _tab = widget.initialTab;
  late String? _month = widget.initialMonth;
  String? _entryId;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  UnseenTotals? get _totals =>
      getIt.isRegistered<UnseenTotals>() ? getIt<UnseenTotals>() : null;

  Future<void> _load() async {
    await _cubit.load(widget.groupId);
    final e = widget.initialEntryId;
    if (e != null && !_cubit.isClosed) {
      _cubit.selectEntry(widget.groupId, e);
    }
    // After the shell's own reads: the badge follows the keys on the device.
    await _totals?.reload().catchError((Object _) {});
  }

  @override
  void didUpdateWidget(ChildShell old) {
    super.didUpdateWidget(old);
    if (old.groupId != widget.groupId) _cubit.selectGroup(widget.groupId);
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: _cubit,
      child: BlocConsumer<ShellCubit, ShellState>(
        listener: (context, s) {
          // The viewed child vanished (merged away): go to the first one.
          if (s.loaded &&
              s.groups.isNotEmpty &&
              s.selectedGroupId != widget.groupId) {
            context.go('/child/${s.selectedGroupId}');
          }
        },
        builder: (context, s) {
          final entry = s.entry;
          if (entry == null) return _Empty(loaded: s.loaded);
          if (entry.entryId != _entryId) {
            // The first entry keeps the requested tab; a switch goes home.
            if (_entryId != null) {
              _tab = ShellTab.home;
              _month = null;
            }
            _entryId = entry.entryId;
          }
          final tabs = tabsFor(entry.scope);
          // Fail closed: a tab the mode does not offer is never built.
          final tab = tabs.contains(_tab) ? _tab : ShellTab.home;
          final brand = brandOrPlaceholder(s, entry);
          final theme = teacherTheme(Theme.of(context).brightness, brand);
          final notice = getIt.isRegistered<RecoveryNotice>()
              ? getIt<RecoveryNotice>()
              : null;
          return AnimatedTheme(
            data: theme,
            duration: mdDuration(context, const Duration(milliseconds: 450)),
            child: Builder(
              builder: (context) => Scaffold(
                body: SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      if (getIt.isRegistered<ExpiredKeyNotices>())
                        ExpiredKeyBanner(notices: getIt<ExpiredKeyNotices>()),
                      Row(
                        children: [
                          Expanded(
                            child: ChildSwitcher(
                              notice: notice?.visible,
                              onDismissNotice: notice?.dismiss,
                            ),
                          ),
                          IconButton(
                            key: const Key('open-teacher'),
                            tooltip: teacherOpenTooltip,
                            icon: TeacherAvatar(brand, size: 32),
                            onPressed: () => context.push(
                              '/child/${widget.groupId}/teacher',
                              extra: TeacherArgs(
                                entry.entryId,
                                _cubit.recheckScope,
                              ),
                            ),
                          ),
                          _Bell(totals: _totals),
                          IconButton(
                            tooltip: shellSettings,
                            icon: const Icon(Icons.settings_outlined),
                            onPressed: () => context.push('/settings'),
                          ),
                        ],
                      ),
                      const TeacherChips(),
                      Expanded(
                        child: KeyedSubtree(
                          key: ValueKey('${entry.entryId}/${tab.name}'),
                          child: MonthDeepLink(
                            month: _month,
                            child: Builder(
                              builder: (context) =>
                                  widget.tabBuilder?.call(
                                    context,
                                    tab,
                                    entry,
                                  ) ??
                                  _Placeholder(label: tabLabel(tab)),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                bottomNavigationBar: MdBottomNav(
                  color: teacherAccent(brand).color,
                  items: [
                    for (final t in tabs)
                      MdNavItem(icon: tabIcon(t), label: tabLabel(t)),
                  ],
                  index: tabs.indexOf(tab),
                  onChanged: (i) => setState(() {
                    _tab = tabs[i];
                    _month = null;
                  }),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The inbox bell with the unseen sum over every key (the app-icon number).
class _Bell extends StatelessWidget {
  const _Bell({required this.totals});
  final UnseenTotals? totals;

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      tooltip: shellNotifications,
      icon: const Icon(Icons.notifications_none),
      onPressed: () => context.push('/notifications'),
    );
    final t = totals;
    if (t == null) return button;
    return StreamBuilder<int>(
      stream: t.stream,
      initialData: t.value,
      builder: (context, snap) {
        final n = snap.data ?? 0;
        return Badge(
          key: const Key('bell-badge'),
          isLabelVisible: n > 0,
          label: Text(n > 99 ? '99+' : '$n'),
          alignment: AlignmentDirectional.topStart,
          offset: const Offset(6, 6),
          child: button,
        );
      },
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: MdEmptyState(
      title: label,
      body: AppLocalizations.of(context).comingSoon,
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.loaded});
  final bool loaded;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          // A dead code leaves no child behind: the notice still shows here.
          if (getIt.isRegistered<ExpiredKeyNotices>())
            ExpiredKeyBanner(notices: getIt<ExpiredKeyNotices>()),
          Expanded(
            child: Center(
              child: loaded
                  ? Padding(
                      padding: const EdgeInsetsDirectional.all(MdSpace.s6),
                      child: MdEmptyState(
                        title: shellNoChildren,
                        action: MdButton(
                          label: switcherAddCode,
                          onPressed: () => context.push('/add-code'),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    ),
  );
}
