import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../l10n/gen/app_localizations.dart';

/// The Phase 4 route table. Screens replace the placeholders task by task.
/// `/child/:groupId` is the tabbed shell; the exam page nests under it.
GoRouter buildRouter() => GoRouter(
  initialLocation: '/welcome',
  routes: [
    _stub('/welcome'),
    _stub('/add-code'),
    GoRoute(
      path: '/child/:groupId',
      builder: (context, state) => const _ComingSoon(),
      routes: [
        GoRoute(
          path: 'exam/:examId',
          builder: (context, state) => const _ComingSoon(),
        ),
      ],
    ),
    _stub('/notifications'),
    _stub('/settings'),
    _stub('/lan'),
  ],
);

GoRoute _stub(String path) =>
    GoRoute(path: path, builder: (context, state) => const _ComingSoon());

class _ComingSoon extends StatelessWidget {
  const _ComingSoon();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: MdEmptyState(
        title: AppLocalizations.of(context).appTitle,
        body: AppLocalizations.of(context).comingSoon,
      ),
    ),
  );
}
