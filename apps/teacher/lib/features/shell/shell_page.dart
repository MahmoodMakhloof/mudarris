import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/sync_host.dart';
import '../../core/teacher_copy.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/alerts_repository.dart';
import '../alerts/alerts_bell.dart';
import '../home/home_page.dart';
import '../subscription/plan_rejection_watcher.dart';
import '../sync/sync_badge.dart';
import '../sync/sync_controls.dart';
import 'recovery_notice.dart';

const _tabs = [
  MdNavItem(icon: Icons.home_outlined, label: 'الرئيسية'),
  MdNavItem(
    icon: Icons.people_outline_rounded,
    label: 'الطلاب',
    section: MdSection.people,
  ),
  MdNavItem(
    icon: Icons.layers_outlined,
    label: 'المجموعات',
    section: MdSection.attendance,
  ),
  MdNavItem(
    icon: Icons.account_balance_wallet_outlined,
    label: 'الحسابات',
    section: MdSection.money,
  ),
  MdNavItem(
    icon: Icons.more_horiz_rounded,
    label: 'المزيد',
    section: MdSection.info,
  ),
];

/// The signed-in frame: the band of the open tab with the bell and the sync indicator, the one-time database
/// recovery notice, the current tab and the bottom navigation.
class ShellPage extends StatelessWidget {
  const ShellPage({
    super.key,
    required this.navigationShell,
    this.sync,
    this.recovery,
    this.alerts,
    this.nested = false,
  });

  final StatefulNavigationShell navigationShell;
  final SyncAccess? sync;
  final RecoveryNoticeSource? recovery;

  /// The staff alerts (online); no bell without it.
  final AlertsAccess? alerts;

  /// A page inside a tab (a student, the attendance sheet) brings its own app
  /// bar with the way back: the tab's bar and the notice step aside for it.
  final bool nested;

  @override
  Widget build(BuildContext context) {
    final controls = sync?.controls;
    return Scaffold(
      appBar: nested
          ? null
          : MdAppBar(
              title: _tabs[navigationShell.currentIndex].label,
              titleWidget: navigationShell.currentIndex == 0
                  ? _HomeTitle(sync: sync)
                  : null,
              section: _tabs[navigationShell.currentIndex].section,
              large: true,
              actions: [
                if (alerts != null)
                  AlertsBell(
                    alerts: alerts!,
                    refreshOn: controls?.watch().map((_) {}),
                    onOpen: () => context.push<void>('/alerts'),
                  ),
                if (controls != null)
                  SyncBadge(
                    status: controls.watch(),
                    onTap: () => context.push('/sync'),
                  ),
              ],
            ),
      body: _withPlanWatcher(
        controls,
        Column(
          children: [
            if (recovery != null && !nested) RecoveryBanner(source: recovery!),
            Expanded(child: navigationShell),
          ],
        ),
      ),
      bottomNavigationBar: MdBottomNav(
        items: _tabs,
        index: navigationShell.currentIndex,
        onChanged: (i) => navigationShell.goBranch(
          i,
          initialLocation: i == navigationShell.currentIndex,
        ),
      ),
    );
  }
}

/// The teacher's name and the day; the tab's name until the profile is here.
class _HomeTitle extends StatelessWidget {
  const _HomeTitle({required this.sync});

  final SyncAccess? sync;

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: sync?.profile?.watch(),
    builder: (context, snap) {
      final p = snap.data;
      return p == null
          ? Text(_tabs.first.label)
          : HomeTitle(
              name: TeacherCopy(p).titleWithName,
              today: tenantToday(p.timezone),
            );
    },
  );
}

Widget _withPlanWatcher(SyncControls? controls, Widget child) =>
    controls == null
    ? child
    : PlanRejectionWatcher(controls: controls, child: child);

/// Shows the recovery notice while the flag is set; dismissing deletes the flag.
class RecoveryBanner extends StatefulWidget {
  const RecoveryBanner({super.key, required this.source});

  final RecoveryNoticeSource source;

  @override
  State<RecoveryBanner> createState() => _RecoveryBannerState();
}

class _RecoveryBannerState extends State<RecoveryBanner> {
  RecoveryNotice? _notice;

  @override
  void initState() {
    super.initState();
    widget.source.read().then((n) {
      if (mounted) setState(() => _notice = n);
    }, onError: (Object _) {});
  }

  Future<void> _dismiss() async {
    setState(() => _notice = null);
    await widget.source.dismiss();
  }

  @override
  Widget build(BuildContext context) {
    final n = _notice;
    if (n == null) return const SizedBox.shrink();
    final c = MdColors.of(context);
    final count = n.lost == null ? 'غير معروف' : '${n.lost}';
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        MdSpace.s4,
        MdSpace.s3,
        MdSpace.s4,
        0,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.warnSoft,
          borderRadius: BorderRadius.circular(MdRadius.md),
          border: Border.all(color: c.warn),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'تعذّر فتح البيانات المحفوظة على هذا الجهاز، فبدأنا بنسخة جديدة '
                'وسنعيد تنزيل بياناتك من الخادم. العمليات التي لم تُرسل من '
                'النسخة القديمة لم نتمكن من استرجاعها (عددها $count).',
                style: MdType.bodyS.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                label: 'حسنًا',
                kind: MdButtonKind.secondary,
                onPressed: _dismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
