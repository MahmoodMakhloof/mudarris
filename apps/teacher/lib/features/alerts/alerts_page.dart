import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/alerts_repository.dart';
import '../auth/auth_cubit.dart';
import '../registrations/registrations_page.dart' show submittedAtLabel;
import '../registrations/registrations_routes.dart';
import '../subscription/subscription_routes.dart';

/// What each kind of alert is about: the page that answers it, the permission it needs, and its mark.
const _kinds =
    <String, ({String route, String? perm, IconData icon, MdSection section})>{
      'pending_registration': (
        route: kRegistrationsRoute,
        perm: kViewStudents,
        icon: Icons.how_to_reg_outlined,
        section: MdSection.people,
      ),
      'plan_limit': _subscription,
      'billing': _subscription,
      'billing_notice': _subscription,
    };

const _subscription = (
  route: kSubscriptionRoute,
  perm: null,
  icon: Icons.workspace_premium_outlined,
  section: MdSection.home,
);

/// Every alert, for a tap on one that leads nowhere by itself.
const kAlertsRoute = '/alerts';

/// Where a tap on a phone notification of [kind] lands. It was sent to who may open it, and the router holds the page to its
/// permission anyway.
String alertTapRoute(String? kind) => _kinds[kind]?.route ?? kAlertsRoute;

/// Where an alert of [kind] leads, or null when it leads nowhere (an unknown kind, or a
/// kind the user may not open). Fails closed.
String? alertRoute(String kind, {required bool Function(String) can}) {
  final k = _kinds[kind];
  if (k == null) return null;
  final perm = k.perm;
  return perm == null || can(perm) ? k.route : null;
}

/// The Arabic text of a failed alerts read.
String alertsErrorAr(Object e) => e is NetworkException
    ? 'مفيش اتصال بالإنترنت. التنبيهات بتتحمّل من النت بس، اتأكد من الاتصال وجرّب تاني.'
    : 'مقدرناش نحمّل التنبيهات. جرّب تاني بعد شوية.';

/// The staff alerts list (online). Opening it marks everything up to the newest
/// alert as seen; the unseen ones stay highlighted for this visit.
class StaffAlertsPage extends StatefulWidget {
  const StaffAlertsPage({super.key, required this.alerts, this.onOpenRoute});

  final AlertsAccess alerts;

  /// Opens the screen an alert leads to.
  final void Function(String route)? onOpenRoute;

  @override
  State<StaffAlertsPage> createState() => _StaffAlertsPageState();
}

class _StaffAlertsPageState extends State<StaffAlertsPage> {
  List<StaffAlert>? _items;
  String? _next;
  Object? _error;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  /// Retry and pull-to-refresh: back to the spinner, then read again.
  Future<void> _load() {
    setState(() {
      _error = null;
      _items = null;
    });
    return _fetch();
  }

  Future<void> _fetch() async {
    final AlertsPage page;
    try {
      page = await widget.alerts.list();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
      return;
    }
    if (!mounted) return;
    setState(() {
      _items = page.items;
      _next = page.next;
    });
    if (page.items.isNotEmpty && page.unseen > 0) {
      try {
        await widget.alerts.seen(page.items.first.id);
      } on Object {
        // The list stays; the next visit marks again.
      }
    }
  }

  Future<void> _more() async {
    final before = _next;
    if (before == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.alerts.list(before: before);
      if (!mounted) return;
      setState(() {
        _items = [...?_items, ...page.items];
        _next = page.next;
      });
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(alertsErrorAr(e))));
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Widget _row(StaffAlert a, String? route) {
    final kind = _kinds[a.kind];
    final icon = kind?.icon ?? Icons.notifications_none;
    return MdListRow(
      title: a.title,
      subtitle: '${a.body}\n${submittedAtLabel(a.createdAt)}',
      subtitleLines: 4,
      leading: a.seen
          ? MdIconTile(icon, quiet: true)
          : MdIconTile(
              icon,
              key: Key('unseen:${a.id}'),
              section: kind?.section ?? MdSection.home,
            ),
      trailing: route == null
          ? null
          : const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: route == null ? null : () => widget.onOpenRoute?.call(route),
    );
  }

  @override
  Widget build(BuildContext context) {
    final err = _error;
    if (err != null) {
      final offline = err is NetworkException;
      return Center(
        child: MdEmptyState(
          key: Key(offline ? 'alertsOffline' : 'alertsError'),
          title: offline ? 'مفيش اتصال' : 'حصلت مشكلة',
          body: alertsErrorAr(err),
          action: MdButton(
            key: const Key('alertsRetry'),
            label: 'جرّب تاني',
            onPressed: _load,
          ),
        ),
      );
    }
    final items = _items;
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) {
      return const Center(
        child: MdEmptyState(
          key: Key('noAlerts'),
          title: 'مفيش تنبيهات',
          body: 'التنبيهات الجديدة هتظهر هنا.',
        ),
      );
    }
    // Read here (it watches); the tap handler must not touch the context.
    final claims = claimsOf(context.watch<AuthCubit>().state);
    final perms = claims == null ? null : PermissionSet.fromClaims(claims);
    bool can(String perm) => perms?.has(perm) ?? false;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        children: [
          MdListGroup(
            children: [
              for (final a in items) _row(a, alertRoute(a.kind, can: can)),
            ],
          ),
          if (_next != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
              child: MdButton(
                key: const Key('alertsMore'),
                label: 'عرض المزيد',
                kind: MdButtonKind.secondary,
                loading: _loadingMore,
                onPressed: _more,
              ),
            ),
        ],
      ),
    );
  }
}
