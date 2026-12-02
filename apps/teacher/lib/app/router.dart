import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../features/auth/auth_cubit.dart';
import '../features/auth/change_password_page.dart';
import '../features/auth/forgot_password_page.dart';
import '../features/auth/login_page.dart';
import '../features/auth/pin_lock_page.dart';
import '../features/auth/signup_page.dart';
import '../features/shell/more_page.dart';
import '../features/shell/shell_page.dart';
import '../features/sync/sync_status_page.dart';
import '../l10n/gen/app_localizations.dart';
import 'app.dart';

/// Routes a signed-out user may reach.
const _guestRoutes = {'/login', '/signup', '/forgot-password'};

/// Routes only meaningful before a session is ready: a ready user is moved on.
const _preReadyRoutes = {
  '/',
  '/splash',
  '/start-failed',
  '/lock',
  '/change-password',
  ..._guestRoutes,
};

/// Where [state] sends [location], or null to stay. The auth state decides the
/// page; no route is reachable around it.
///
/// [AuthLocked] sends EVERY location to `/lock` (a redirect, not a push over the
/// shell), so the shell leaves the widget tree and Back cannot reveal it.
String? authRedirect(AuthState state, String location) {
  final target = switch (state) {
    AuthStarting() => '/splash',
    AuthStartFailed() => '/start-failed',
    AuthLocked() => '/lock',
    AuthMustChangePassword() => '/change-password',
    AuthSignedOut() || AuthExpired() =>
      _guestRoutes.contains(location) ? location : '/login',
    AuthReady(:final claims) =>
      _preReadyRoutes.contains(location)
          ? '/home'
          : _moreRedirect(claims, location) ?? location,
  };
  return target == location ? null : target;
}

/// `/more/<section>` needs its entry's permission; an unknown section or a missing
/// permission goes back to `/more` (fails closed). Null for any other location.
String? _moreRedirect(Claims claims, String location) {
  if (!location.startsWith('/more/')) return null;
  final entry = kMoreEntries.where((e) => e.route == location);
  if (entry.isEmpty) return '/more';
  final perm = entry.first.perm;
  if (perm == null || PermissionSet.fromClaims(claims).has(perm)) return null;
  return '/more';
}

/// Re-runs the router's redirect on every auth state change.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Stream<AuthState> stream) {
    _sub = stream.listen((_) => notifyListeners());
  }

  late final StreamSubscription<AuthState> _sub;

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}

GoRouter buildRouter({required AuthCubit auth}) {
  final refresh = _AuthRefresh(auth.stream);
  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) =>
        authRedirect(auth.state, state.uri.path),
    routes: [
      GoRoute(path: '/', builder: (context, state) => const _Splash()),
      GoRoute(path: '/splash', builder: (context, state) => const _Splash()),
      GoRoute(
        path: '/start-failed',
        builder: (context, state) => const _StartFailed(),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) => LoginPage(
          onSignup: () => context.go('/signup'),
          onForgotPassword: () => context.go('/forgot-password'),
        ),
      ),
      GoRoute(
        path: '/signup',
        builder: (context, state) =>
            SignupPage(onLogin: () => context.go('/login')),
      ),
      GoRoute(
        path: '/forgot-password',
        builder: (context, state) =>
            ForgotPasswordPage(onBack: () => context.go('/login')),
      ),
      GoRoute(
        path: '/change-password',
        builder: (context, state) => const ChangePasswordPage(),
      ),
      GoRoute(path: '/lock', builder: (context, state) => const PinLockPage()),
      GoRoute(
        path: '/sync',
        builder: (context, state) {
          final controls = AppServices.of(context).sync?.controls;
          return controls == null
              ? const _SyncUnavailable()
              : SyncStatusPage(controls: controls);
        },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) {
          final services = AppServices.of(context);
          return ShellPage(
            navigationShell: shell,
            sync: services.sync,
            recovery: services.recovery,
          );
        },
        branches: [
          _tab('/home'),
          _tab('/students'),
          _tab('/groups'),
          _tab('/accounts'),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/more',
                builder: (context, state) => const MorePage(),
                routes: [
                  GoRoute(
                    path: ':section',
                    builder: (context, state) => const _ComingSoon(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

StatefulShellBranch _tab(String path) => StatefulShellBranch(
  routes: [
    GoRoute(path: path, builder: (context, state) => const _ComingSoon()),
  ],
);

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// `/sync` while no sync session exists (never an endless spinner).
class _SyncUnavailable extends StatelessWidget {
  const _SyncUnavailable();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('حالة المزامنة')),
    body: Center(
      child: MdEmptyState(
        title: 'المزامنة غير متاحة الآن',
        body: 'ستعمل المزامنة بعد تسجيل الدخول.',
        action: MdButton(
          label: 'رجوع',
          onPressed: () => context.go('/home'),
        ),
      ),
    ),
  );
}

class _ComingSoon extends StatelessWidget {
  const _ComingSoon();

  @override
  Widget build(BuildContext context) => Center(
    child: MdEmptyState(
      title: AppLocalizations.of(context).appTitle,
      body: AppLocalizations.of(context).comingSoon,
    ),
  );
}

/// [AuthStartFailed]: the stored session could not be read (nothing was cleared).
class _StartFailed extends StatelessWidget {
  const _StartFailed();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: MdEmptyState(
        title: 'تعذّر فتح الجلسة',
        body: 'حدثت مشكلة أثناء قراءة بيانات الدخول المحفوظة. لم يُمسح شيء.',
        action: MdButton(
          label: 'إعادة المحاولة',
          onPressed: () => context.read<AuthCubit>().start(),
        ),
      ),
    ),
  );
}
