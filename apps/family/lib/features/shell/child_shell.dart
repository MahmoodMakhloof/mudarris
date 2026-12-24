import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/di.dart';
import '../../app/teacher_theme.dart';
import '../../core/labels.dart';
import '../../data/consents.dart';
import '../../data/expired_keys.dart';
import '../../data/keyring_store.dart';
import '../../data/recovery_notice.dart';
import '../../l10n/gen/app_localizations.dart';
import '../classes/classes_page.dart' show ClassesArgs;
import '../consent/consent_page.dart';
import '../month/month_deep_link.dart';
import '../notifications/unseen_totals.dart';
import '../switcher/child_switcher.dart';
import '../teacher/teacher_page.dart' show TeacherArgs;
import 'expired_key_banner.dart';
import 'shell_cubit.dart';
import 'shell_links.dart';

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
    await _askConsent();
  }

  /// A page of its own over this one, when a guardian still has to agree (see [Consents]).
  Future<void> _askConsent() async {
    if (!getIt.isRegistered<Consents>()) return;
    final consents = getIt<Consents>();
    final due = await consents.due().catchError((Object _) => <ConsentDue>[]);
    if (due.isEmpty || !mounted) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ConsentPage(due: due, consents: consents),
      ),
    );
  }

  /// The route changed under this same page: another child was picked, or a code was added from here, of a new child or one
  /// more of this one. The list this page holds may not have it yet, so it is read again.
  @override
  void didUpdateWidget(ChildShell old) {
    super.didUpdateWidget(old);
    if (old.groupId != widget.groupId ||
        old.initialEntryId != widget.initialEntryId) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  void _openTab(ShellTab tab) => setState(() {
    _tab = tab;
    _month = null;
  });

  void _openTeacher(KeyEntry entry, TeacherBrand brand) => context.push(
    '/child/${widget.groupId}/teacher',
    extra: TeacherArgs(
      entry.entryId,
      _cubit.recheckScope,
      accent: teacherAccent(brand),
    ),
  );

  void _openClasses(KeyEntry entry, TeacherBrand brand) => context.push(
    '/child/${widget.groupId}/classes?entry=${Uri.encodeQueryComponent(entry.entryId)}',
    extra: ClassesArgs(_cubit.recheckScope, accent: teacherAccent(brand)),
  );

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
                body: ShellLinks(
                  openTab: (t) {
                    if (tabs.contains(t)) _openTab(t);
                  },
                  openTeacher: () => _openTeacher(entry, brand),
                  openClasses: () => _openClasses(entry, brand),
                  child: Column(
                    children: [
                      _Header(
                        brand: brand,
                        totals: _totals,
                        notice: notice,
                        onTeacher: () => _openTeacher(entry, brand),
                      ),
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
                  onChanged: (i) => _openTab(tabs[i]),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The top of every tab, solid in the teacher's colour up under the status bar: the teacher's picture (opens their
/// page), whose child this is (opens the switcher), the inbox and the settings. Each tab's own band carries on below it.
class _Header extends StatelessWidget {
  const _Header({
    required this.brand,
    required this.totals,
    required this.notice,
    required this.onTeacher,
  });

  final TeacherBrand brand;
  final UnseenTotals? totals;
  final RecoveryNotice? notice;
  final VoidCallback onTeacher;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
    ),
    child: TeacherBand(
      padding: EdgeInsetsDirectional.zero,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (getIt.isRegistered<ExpiredKeyNotices>())
              ExpiredKeyBanner(notices: getIt<ExpiredKeyNotices>()),
            if (notice != null)
              RecoveryNoticeBanner(
                visible: notice!.visible,
                onDismiss: notice!.dismiss,
              ),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 4, 4),
              child: Row(
                children: [
                  IconButton(
                    key: const Key('open-teacher'),
                    tooltip: teacherOpenTooltip,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 56,
                      height: 56,
                    ),
                    icon: TeacherAvatar(brand, size: 42, onBand: true),
                    onPressed: onTeacher,
                  ),
                  const Expanded(child: ChildSwitcher()),
                  _Bell(totals: totals),
                  IconButton(
                    tooltip: shellSettings,
                    icon: const Icon(Icons.settings_outlined),
                    onPressed: () => context.push('/settings'),
                  ),
                ],
              ),
            ),
            const TeacherChips(),
          ],
        ),
      ),
    ),
  );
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
          // Onto the bell's own corner; the button around it is twice its size.
          offset: const Offset(-8, 8),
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
