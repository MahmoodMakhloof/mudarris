import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../features/code_entry/code_entry_page.dart';
import '../features/code_entry/redeem_cubit.dart';
import '../features/onboarding/welcome_page.dart';
import '../features/shell/child_shell.dart';
import '../features/shell/family_tabs.dart';
import '../l10n/gen/app_localizations.dart';
import 'di.dart';

/// The Phase 4 route table. Screens replace the placeholders task by task.
/// `/child/:groupId` is the tabbed shell; the exam page nests under it.
GoRouter buildRouter() => GoRouter(
  initialLocation: '/welcome',
  routes: [
    GoRoute(path: '/welcome', builder: (context, state) => const WelcomePage()),
    GoRoute(
      path: '/add-code',
      builder: (context, state) => BlocProvider(
        create: (_) => getIt<RedeemCubit>(),
        child: const CodeEntryPage(),
      ),
    ),
    GoRoute(
      path: '/child/:groupId',
      builder: (context, state) => ChildShell(
        groupId: state.pathParameters['groupId']!,
        tabBuilder: familyTabBuilder,
      ),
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
