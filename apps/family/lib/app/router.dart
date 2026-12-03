import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../data/child_groups.dart';
import '../features/code_entry/code_entry_page.dart';
import '../features/code_entry/redeem_cubit.dart';
import '../features/exams/exam_detail_page.dart';
import '../features/notifications/notification_prefs_page.dart';
import '../features/notifications/notifications_page.dart';
import '../features/onboarding/welcome_page.dart';
import '../features/settings/about_page.dart';
import '../features/settings/keys_page.dart';
import '../features/settings/settings_page.dart';
import '../features/shell/child_shell.dart';
import '../features/shell/family_tabs.dart';
import '../features/shell/shell_cubit.dart' show ShellTab;
import '../features/teacher/teacher_page.dart';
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
        initialEntryId: state.uri.queryParameters['entry'],
      ),
      routes: [
        // The accounts tab as a route. Guarded: a group with no parent entry
        // (a student-only child) goes home and never reaches the money code.
        GoRoute(
          path: 'money',
          redirect: (context, state) async {
            final gid = state.pathParameters['groupId']!;
            final groups = await getIt<ChildGroups>().groups();
            final g = groups.where((g) => g.groupId == gid).firstOrNull;
            final parent =
                g != null &&
                g.entries.any((e) => e.scope == FamilyScope.parent);
            return parent ? null : '/child/$gid';
          },
          builder: (context, state) => ChildShell(
            groupId: state.pathParameters['groupId']!,
            tabBuilder: familyTabBuilder,
            initialTab: ShellTab.accounts,
            initialEntryId: state.uri.queryParameters['entry'],
          ),
        ),
        // Notification deep links: a month tab on a given key and month.
        for (final (path, tab) in [
          ('attendance', ShellTab.attendance),
          ('homework', ShellTab.homework),
        ])
          GoRoute(
            path: path,
            builder: (context, state) => ChildShell(
              groupId: state.pathParameters['groupId']!,
              tabBuilder: familyTabBuilder,
              initialTab: tab,
              initialEntryId: state.uri.queryParameters['entry'],
              initialMonth: state.uri.queryParameters['month'],
            ),
          ),
        // The teacher's profile; both scopes read it. Outside the shell like
        // the exam page, so it themes itself from the profile it loads.
        GoRoute(
          path: 'teacher',
          builder: (context, state) => TeacherRoute(
            groupId: state.pathParameters['groupId']!,
            args: state.extra is TeacherArgs
                ? state.extra! as TeacherArgs
                : null,
          ),
        ),
        GoRoute(
          path: 'exam/:examId',
          builder: (context, state) => ExamDetailRoute(
            groupId: state.pathParameters['groupId']!,
            examId: state.pathParameters['examId']!,
            args: state.extra is ExamDetailArgs
                ? state.extra! as ExamDetailArgs
                : null,
          ),
        ),
      ],
    ),
    GoRoute(
      path: '/notifications',
      builder: (context, state) => const NotificationsPage(),
      routes: [
        GoRoute(
          path: 'prefs/:entryId',
          builder: (context, state) =>
              NotificationPrefsRoute(entryId: state.pathParameters['entryId']!),
        ),
      ],
    ),
    GoRoute(
      path: '/settings',
      builder: (context, state) => const SettingsPage(),
      routes: [
        GoRoute(path: 'keys', builder: (context, state) => const KeysPage()),
        GoRoute(path: 'about', builder: (context, state) => const AboutPage()),
      ],
    ),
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
