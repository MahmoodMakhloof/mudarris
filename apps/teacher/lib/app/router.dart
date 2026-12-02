import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../l10n/gen/app_localizations.dart';

/// Stub router (ruling P3-19): one placeholder route. Task 15 replaces it
/// with the real shell and auth redirects.
GoRouter buildRouter() => GoRouter(
  routes: [
    GoRoute(path: '/', builder: (context, state) => const _Placeholder()),
  ],
);

class _Placeholder extends StatelessWidget {
  const _Placeholder();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: Center(
        child: MdEmptyState(title: l10n.appTitle, body: l10n.comingSoon),
      ),
    );
  }
}
