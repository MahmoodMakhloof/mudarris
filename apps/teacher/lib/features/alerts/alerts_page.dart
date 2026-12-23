import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/alerts_repository.dart';
import '../auth/auth_cubit.dart';
import '../registrations/registrations_page.dart' show submittedAtLabel;
import '../registrations/registrations_routes.dart';

/// Where an alert leads, or null when it leads nowhere (an unknown kind, or a
/// kind the user may not open). Fails closed.
String? alertRoute(StaffAlert a, {required bool Function(String) can}) =>
    switch (a.kind) {
      'pending_registration' when can(kViewStudents) => kRegistrationsRoute,
      _ => null,
    };

/// The Arabic text of a failed alerts read.
String alertsErrorAr(Object e) => e is NetworkException
    ? 'مفيش اتصال بالإنترنت. التنبيهات بتتحمّل من النت بس، اتأكد من الاتصال وجرّب تاني.'
    : 'تعذّر تحميل التنبيهات. حاول تاني بعد شوية.';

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
            label: 'إعادة المحاولة',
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
    final c = MdColors.of(context);
    // Read here (it watches); the tap handler must not touch the context.
    final claims = claimsOf(context.watch<AuthCubit>().state);
    final perms = claims == null ? null : PermissionSet.fromClaims(claims);
    bool can(String perm) => perms?.has(perm) ?? false;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        children: [
          for (final a in items)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: MdListRow(
                title: a.title,
                subtitle: '${a.body}\n${submittedAtLabel(a.createdAt)}',
                leading: a.seen
                    ? Icon(Icons.notifications_none, color: c.textMuted)
                    : Icon(
                        Icons.notifications_active,
                        key: Key('unseen:${a.id}'),
                        color: c.primary,
                      ),
                onTap: () {
                  final route = alertRoute(a, can: can);
                  if (route != null) widget.onOpenRoute?.call(route);
                },
              ),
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
