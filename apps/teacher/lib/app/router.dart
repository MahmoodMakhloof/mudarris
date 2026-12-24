import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../data/repos/attendance_repository.dart';
import '../data/repos/profile_repository.dart';
import '../features/activity/activity_page.dart';
import '../features/activity/activity_routes.dart';
import '../features/alerts/alerts_page.dart';
import '../features/attendance/attendance_routes.dart';
import '../features/attendance/qr_scanner.dart';
import '../features/attendance/roll_call_page.dart';
import '../features/attendance/scan_page.dart';
import '../features/auth/auth_cubit.dart';
import '../features/auth/change_password_page.dart';
import '../features/auth/forgot_password_page.dart';
import '../features/auth/login_page.dart';
import '../features/auth/pin_lock_page.dart';
import '../features/auth/signup_page.dart';
import '../features/cards/print_cards_page.dart';
import '../features/cash/reports_page.dart';
import '../features/classes/group_classes.dart';
import '../features/exam_paper/exam_paper_kit.dart';
import '../features/exam_paper/load_paper_kit.dart';
import '../features/exam_paper/print_exam_page.dart';
import '../features/exam_paper/scan_sheets_page.dart';
import '../features/exam_paper/sheet_camera.dart';
import '../features/exam_server/presentation/live_control_page.dart';
import '../features/exams/essay_grading_page.dart';
import '../features/exams/exam_control_page.dart';
import '../features/exams/exam_form_page.dart';
import '../features/exams/exam_questions_picker.dart';
import '../features/exams/exam_routes.dart';
import '../features/exams/exams_list_page.dart';
import '../features/exams/paper_entry_page.dart';
import '../features/exams/result_detail_page.dart';
import '../features/exams/results_page.dart';
import '../features/followup/follow_up_page.dart';
import '../features/groups/group_form_page.dart';
import '../features/groups/group_page.dart';
import '../features/groups/groups_list_page.dart';
import '../features/home/home_page.dart';
import '../features/homework/homework_page.dart';
import '../features/money/adjustments_page.dart';
import '../features/money/billing_calendar_page.dart';
import '../features/money/conflicts_page.dart';
import '../features/money/group_extra_page.dart';
import '../features/money/invoices_page.dart';
import '../features/money/money_routes.dart';
import '../features/money/unpaid_page.dart';
import '../features/onboarding/onboarding_flow.dart';
import '../features/public_page/page_words_page.dart';
import '../features/public_page/public_page_page.dart';
import '../features/question_bank/lessons_page.dart';
import '../features/question_bank/question_bank_page.dart';
import '../features/question_bank/question_bank_routes.dart';
import '../features/question_bank/question_form_page.dart';
import '../features/registrations/convert_registration_page.dart';
import '../features/registrations/registrations_page.dart';
import '../features/registrations/registrations_routes.dart';
import '../features/settings/billing_rules_page.dart';
import '../features/settings/data_page.dart';
import '../features/settings/exemption_reasons_page.dart';
import '../features/settings/lan_exam_settings_page.dart';
import '../features/settings/links_page.dart';
import '../features/settings/notifications_settings_page.dart';
import '../features/settings/pay_to_page.dart';
import '../features/settings/profile_settings_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/teaching_settings_page.dart';
import '../features/shell/more_page.dart';
import '../features/shell/shell_page.dart';
import '../features/staff/staff_form_page.dart';
import '../features/staff/staff_list_page.dart';
import '../features/staff/staff_routes.dart';
import '../features/students/student_detail_page.dart';
import '../features/students/student_form_page.dart';
import '../features/students/student_import_page.dart';
import '../features/students/student_tabs.dart';
import '../features/students/students_list_page.dart';
import '../features/subscription/plan_preflight.dart';
import '../features/subscription/subscription_page.dart';
import '../features/sync/sync_status_page.dart';
import '../features/whatsapp/send_center_page.dart';
import '../features/whatsapp/send_round_page.dart';
import '../features/whatsapp/templates_page.dart';
import '../features/whatsapp/whatsapp_routes.dart';
import '../l10n/gen/app_localizations.dart';
import 'app.dart';
import 'permission_gate.dart' show kOwnerOnly;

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
    AuthSignedOut() ||
    AuthExpired() => _guestRoutes.contains(location) ? location : '/login',
    AuthReady(:final claims) =>
      _preReadyRoutes.contains(location)
          ? '/home'
          : _moreRedirect(claims, location) ??
                _accountsRedirect(claims, location) ??
                _groupsRedirect(claims, location) ??
                _studentsRedirect(claims, location) ??
                location,
  };
  return target == location ? null : target;
}

/// `/more/<section>` and every page nested under it need the section entry's
/// permission (matched by section prefix, so `/more/settings/billing` is held to
/// `manage_settings`); an unknown section or a missing permission goes back to
/// `/more` (fails closed). An unknown page nested in a known section goes to the
/// section's own page. Null for any other location.
String? _moreRedirect(Claims claims, String location) {
  if (!location.startsWith('/more/')) return null;
  final entry = kMoreEntries.where(
    (e) => location == e.route || location.startsWith('${e.route}/'),
  );
  if (entry.isEmpty) return '/more';
  // The most specific entry owns the page (`/more/exams/bank` over `/more/exams`).
  final section = entry.reduce(
    (a, b) => b.route.length > a.route.length ? b : a,
  );
  final perm = section.perm;
  if (perm != null && !PermissionSet.fromClaims(claims).has(perm)) {
    return '/more';
  }
  if (location == kPayToRoute &&
      !PermissionSet.fromClaims(claims).has(kOwnerOnly)) {
    return section.route;
  }
  if (location == section.route || kSettingsRoutes.contains(location)) {
    return null;
  }
  // A known nested page is held to its own permission on top of the section's.
  final nestedPerm =
      kMoreNestedRoutes[location] ??
      kMoneyNestedRoutes[location] ??
      kWhatsAppNestedRoutes[location] ??
      registrationsNestedPermission(location) ??
      questionBankNestedPermission(location) ??
      examsNestedPermission(location) ??
      staffNestedPermission(location);
  if (nestedPerm != null && PermissionSet.fromClaims(claims).has(nestedPerm)) {
    return null;
  }
  return section.route;
}

/// `/accounts/extra` changes invoices: without `edit_invoices` the user stays on the tab (fails closed).
String? _accountsRedirect(Claims claims, String location) =>
    location == kGroupExtraRoute &&
        !PermissionSet.fromClaims(claims).has('edit_invoices')
    ? '/accounts'
    : null;

/// `/groups/new` and `/groups/<id>/edit` (the form) need `edit_groups`, and a
/// group's page `view_groups`; without it the user goes back to the list (fails
/// closed). Null for any other location.
String? _groupsRedirect(Claims claims, String location) {
  if (!location.startsWith('/groups/')) return null;
  final form = location == '/groups/new' || location.endsWith('/edit');
  final perm = form ? 'edit_groups' : 'view_groups';
  return PermissionSet.fromClaims(claims).has(perm) ? null : '/groups';
}

/// `/students/new`, `/students/import` and `/students/<id>/edit` need `edit_students`;
/// `/students/print-cards` and `/students/follow-up` need `view_students`; without it the user goes back
/// to the list (fails closed). Null for any other location.
String? _studentsRedirect(Claims claims, String location) {
  if (!location.startsWith('/students/')) return null;
  if (location == '/students/print-cards' || location == kFollowUpRoute) {
    return PermissionSet.fromClaims(claims).has('view_students')
        ? null
        : '/students';
  }
  final isForm =
      location == '/students/new' ||
      location == '/students/import' ||
      (location.endsWith('/edit') && location.split('/').length == 4);
  if (!isForm) return null;
  return PermissionSet.fromClaims(claims).has('edit_students')
      ? null
      : '/students';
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
    redirect: (context, state) => authRedirect(auth.state, state.uri.path),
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
      GoRoute(
        path: '/alerts',
        builder: (context, state) {
          final alerts = AppServices.of(context).alerts;
          return alerts == null
              ? const _SyncUnavailable()
              : Scaffold(
                  appBar: const MdAppBar(title: 'التنبيهات'),
                  body: StaffAlertsPage(
                    alerts: alerts,
                    onOpenRoute: (route) => context.go(route),
                  ),
                );
        },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) {
          final services = AppServices.of(context);
          return OnboardingGate(
            profile: services.sync?.profile,
            child: ShellPage(
              navigationShell: shell,
              sync: services.sync,
              recovery: services.recovery,
              alerts: services.alerts,
              nested: state.uri.pathSegments.length > 1,
              onExamPage: isExamLivePage(state.uri.path),
            ),
          );
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => _home(context),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/students',
                builder: (context, state) {
                  final sync = AppServices.of(context).sync;
                  final students = sync?.students;
                  return students == null
                      ? const _ComingSoon()
                      : StudentsListPage(
                          students: students,
                          groups: sync?.groups,
                        );
                },
                routes: [
                  GoRoute(
                    path: 'new',
                    builder: (context, state) => _studentForm(
                      context,
                      null,
                      groupId: state.uri.queryParameters['group'],
                    ),
                  ),
                  GoRoute(
                    path: 'import',
                    builder: (context, state) => _studentImport(
                      context,
                      state.uri.queryParameters['group'],
                    ),
                  ),
                  GoRoute(
                    path: 'print-cards',
                    builder: (context, state) => _printCards(
                      context,
                      state.uri.queryParameters['student'],
                    ),
                  ),
                  GoRoute(
                    path: 'follow-up',
                    builder: (context, state) => _followUp(context),
                  ),
                  GoRoute(
                    path: ':id',
                    builder: (context, state) => _studentDetail(
                      context,
                      state.pathParameters['id']!,
                      state.uri.queryParameters['tab'],
                    ),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        builder: (context, state) =>
                            _studentForm(context, state.pathParameters['id']),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/groups',
                builder: (context, state) {
                  final sync = AppServices.of(context).sync;
                  final groups = sync?.groups;
                  return groups == null
                      ? const _ComingSoon()
                      : GroupsListPage(
                          groups: groups,
                          classes: sync?.classes,
                          students: sync?.students,
                        );
                },
                routes: [
                  GoRoute(
                    path: 'new',
                    builder: (context, state) => _groupForm(context, null),
                  ),
                  GoRoute(
                    path: ':id',
                    builder: (context, state) =>
                        _group(context, state.pathParameters['id']!),
                    routes: [
                      GoRoute(
                        path: 'classes',
                        builder: (context, state) =>
                            _groupClasses(context, state.pathParameters['id']!),
                      ),
                      GoRoute(
                        path: 'edit',
                        builder: (context, state) =>
                            _groupForm(context, state.pathParameters['id']),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/accounts',
                builder: (context, state) => _invoices(context),
                routes: [
                  GoRoute(
                    path: 'extra',
                    builder: (context, state) => _groupExtra(
                      context,
                      state.uri.queryParameters['group'],
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/more',
                builder: (context, state) => MorePage(
                  registrations: AppServices.of(context).sync?.registrations,
                ),
                routes: [
                  GoRoute(
                    path: 'settings',
                    builder: (context, state) =>
                        SettingsPage(onOpen: (route) => context.push(route)),
                    routes: [
                      _settingsRoute(
                        'profile',
                        (p) => ProfileSettingsPage(profile: p),
                      ),
                      _settingsRoute(
                        'teaching',
                        (p) => TeachingSettingsPage(profile: p),
                      ),
                      _settingsRoute(
                        'billing',
                        (p) => BillingRulesPage(profile: p),
                      ),
                      _settingsRoute('pay-to', (p) => PayToPage(profile: p)),
                      GoRoute(
                        path: 'exemptions',
                        builder: (context, state) {
                          final sync = AppServices.of(context).sync;
                          final profile = sync?.profile;
                          return profile == null
                              ? const _SyncUnavailable()
                              : ExemptionReasonsPage(
                                  profile: profile,
                                  students: sync?.students,
                                );
                        },
                      ),
                      _settingsRoute(
                        'notifications',
                        (p) => NotificationsSettingsPage(profile: p),
                      ),
                      _settingsRoute('links', (p) => LinksPage(profile: p)),
                      GoRoute(
                        path: 'page',
                        builder: (context, state) {
                          final profile = AppServices.of(context).sync?.profile;
                          return profile == null
                              ? const _SyncUnavailable()
                              : PublicPagePage(
                                  profile: profile,
                                  onOpen: (route) => context.push(route),
                                );
                        },
                        routes: [
                          _settingsRoute(
                            'words',
                            (p) => PageWordsPage(profile: p),
                          ),
                        ],
                      ),
                      GoRoute(
                        path: 'calendar',
                        builder: (context, state) => _calendar(context),
                      ),
                      GoRoute(
                        path: 'lan',
                        builder: (context, state) {
                          final api = AppServices.of(context).examFiles;
                          return LanExamSettingsPage(
                            source: api == null
                                ? null
                                : ExamFilesLanSecretSource(api),
                          );
                        },
                      ),
                      GoRoute(
                        path: 'data',
                        builder: (context, state) =>
                            DataPage(account: AppServices.of(context).account),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'attendance',
                    builder: (context, state) =>
                        _rollCall(context, state.uri.queryParameters['group']),
                    routes: [
                      GoRoute(
                        path: 'scan',
                        builder: (context, state) => _scan(
                          context,
                          fromGroupId: state.uri.queryParameters['group'],
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'homework',
                    builder: (context, state) =>
                        _homework(context, state.uri.queryParameters['group']),
                  ),
                  GoRoute(
                    path: 'unpaid',
                    builder: (context, state) => _unpaid(context),
                    routes: [
                      GoRoute(
                        path: 'conflicts',
                        builder: (context, state) => _conflicts(context),
                      ),
                      GoRoute(
                        path: 'adjustments',
                        builder: (context, state) => _adjustments(context),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'registrations',
                    builder: (context, state) => _registrations(context),
                    routes: [
                      GoRoute(
                        path: ':id/convert',
                        builder: (context, state) => _convertRegistration(
                          context,
                          state.pathParameters['id']!,
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'subscription',
                    builder: (context, state) => _subscription(context),
                  ),
                  GoRoute(
                    path: 'whatsapp',
                    builder: (context, state) => _sendCenter(context),
                    routes: [
                      GoRoute(
                        path: 'templates',
                        builder: (context, state) =>
                            _whatsappTemplates(context),
                      ),
                      GoRoute(
                        path: 'send',
                        builder: (context, state) =>
                            _sendRound(context, state.uri.queryParameters),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'activity',
                    builder: (context, state) =>
                        _activity(context, state.uri.queryParameters['who']),
                  ),
                  GoRoute(
                    path: 'employees',
                    builder: (context, state) => _staffList(context),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => _staffForm(context, null),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) =>
                            _staffForm(context, state.pathParameters['id']),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'exams',
                    builder: (context, state) => _examsList(context),
                    routes: [
                      GoRoute(
                        path: 'bank',
                        builder: (context, state) => _bankLessons(context),
                        routes: [
                          GoRoute(
                            path: 'questions',
                            builder: (context, state) =>
                                _bankQuestions(context),
                            routes: [
                              GoRoute(
                                path: 'new',
                                builder: (context, state) => _bankForm(context),
                              ),
                              GoRoute(
                                path: ':id',
                                builder: (context, state) => _bankForm(
                                  context,
                                  questionId: state.pathParameters['id'],
                                ),
                              ),
                            ],
                          ),
                          GoRoute(
                            path: 'lessons/:id',
                            builder: (context, state) => _bankQuestions(
                              context,
                              lessonId: state.pathParameters['id'],
                            ),
                            routes: [
                              GoRoute(
                                path: 'new',
                                builder: (context, state) => _bankForm(
                                  context,
                                  lessonId: state.pathParameters['id'],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => _examForm(context, null),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) =>
                            _examControl(context, state.pathParameters['id']!),
                        routes: [
                          GoRoute(
                            path: 'edit',
                            builder: (context, state) =>
                                _examForm(context, state.pathParameters['id']),
                          ),
                          GoRoute(
                            path: 'questions',
                            builder: (context, state) => _examQuestions(
                              context,
                              state.pathParameters['id']!,
                            ),
                          ),
                          GoRoute(
                            path: 'results',
                            builder: (context, state) => _examResults(
                              context,
                              state.pathParameters['id']!,
                            ),
                            routes: [
                              GoRoute(
                                path: ':studentId',
                                builder: (context, state) => _examResult(
                                  context,
                                  state.pathParameters['id']!,
                                  state.pathParameters['studentId']!,
                                ),
                              ),
                            ],
                          ),
                          GoRoute(
                            path: 'paper',
                            builder: (context, state) => _examPaper(
                              context,
                              state.pathParameters['id']!,
                            ),
                            routes: [
                              GoRoute(
                                path: ':studentId',
                                builder: (context, state) => _examPaperSheet(
                                  context,
                                  state.pathParameters['id']!,
                                  state.pathParameters['studentId']!,
                                ),
                              ),
                            ],
                          ),
                          GoRoute(
                            path: 'essays',
                            builder: (context, state) => _examEssays(
                              context,
                              state.pathParameters['id']!,
                            ),
                          ),
                          GoRoute(
                            path: 'live',
                            builder: (context, state) =>
                                _examLive(context, state.pathParameters['id']!),
                          ),
                          GoRoute(
                            path: 'print',
                            builder: (context, state) => _examPrint(
                              context,
                              state.pathParameters['id']!,
                            ),
                          ),
                          GoRoute(
                            path: 'scan',
                            builder: (context, state) =>
                                _examScan(context, state.pathParameters['id']!),
                          ),
                        ],
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'reports',
                    builder: (context, state) =>
                        _report(context, state.uri.queryParameters['view']),
                  ),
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

/// A settings page that needs the profile of the current session.
GoRoute _settingsRoute(
  String path,
  Widget Function(ProfileAccess profile) page,
) => GoRoute(
  path: path,
  builder: (context, state) {
    final profile = AppServices.of(context).sync?.profile;
    return profile == null ? const _SyncUnavailable() : page(profile);
  },
);

Widget _rollCall(BuildContext context, String? groupId) {
  final sync = AppServices.of(context).sync;
  final attendance = sync?.attendance;
  final students = sync?.students;
  final groups = sync?.groups;
  return attendance == null || students == null || groups == null
      ? const _SyncUnavailable()
      : Scaffold(
          body: RollCallPage(
            initialGroupId: groupId,
            attendance: attendance,
            students: students,
            groups: groups,
            classes: sync?.classes,
            bank: sync?.questionBank,
          ),
        );
}

Widget _homework(BuildContext context, String? groupId) {
  final sync = AppServices.of(context).sync;
  final homework = sync?.homework;
  final students = sync?.students;
  final groups = sync?.groups;
  return homework == null || students == null || groups == null
      ? const _SyncUnavailable()
      : Scaffold(
          body: HomeworkPage(
            initialGroupId: groupId,
            homework: homework,
            students: students,
            groups: groups,
            attendance: sync?.attendance,
            classes: sync?.classes,
            bank: sync?.questionBank,
          ),
        );
}

Widget _invoices(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final money = sync?.money;
  final students = sync?.students;
  return money == null || students == null
      ? const _SyncUnavailable()
      : InvoicesPage(
          money: money,
          students: students,
          profile: sync?.profile,
          groups: sync?.groups,
          onOpenUnpaid: () => context.push('/more/unpaid'),
          cash: sync?.cash,
          onOpenCash: () => context.push(kReportsRoute),
          onAddExtra: () => context.push(kGroupExtraRoute),
          onOpenRules: () => context.push('/more/settings/billing'),
        );
}

Widget _groupExtra(BuildContext context, String? groupId) {
  final sync = AppServices.of(context).sync;
  final money = sync?.money;
  final groups = sync?.groups, students = sync?.students;
  return money == null || groups == null || students == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(
            title: 'مبلغ على مجموعة',
            section: MdSection.money,
          ),
          body: GroupExtraPage(
            money: money,
            groups: groups,
            students: students,
            profile: sync?.profile,
            groupId: groupId,
            onDone: () => context.pop(),
          ),
        );
}

Widget _followUp(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final followUp = sync?.followUp;
  final attendance = sync?.attendance;
  return followUp == null || attendance == null
      ? const _SyncUnavailable()
      : FollowUpPage(
          followUp: followUp,
          attendance: attendance,
          groups: sync?.groups,
          money: sync?.money,
        );
}

Widget _unpaid(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final money = sync?.money;
  final students = sync?.students;
  return money == null || students == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(title: 'المتأخرات', section: MdSection.money),
          body: UnpaidPage(
            money: money,
            students: students,
            groups: sync?.groups,
            profile: sync?.profile,
            onOpenConflicts: () => context.push(kConflictsRoute),
            onOpenAdjustments: () => context.push(kAdjustmentsRoute),
            onRemindAll: () => context.push(sendRoute(SendTo.owing)),
            onOpenRules: () => context.push('/more/settings/billing'),
          ),
        );
}

Widget _conflicts(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final money = sync?.money;
  final students = sync?.students;
  return money == null || students == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(
            title: 'دفعات للمراجعة',
            section: MdSection.money,
          ),
          body: ConflictsPage(
            money: money,
            students: students,
            onOpenAccount: (id) => context.push('/students/$id?tab=money'),
          ),
        );
}

Widget _adjustments(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final money = sync?.money;
  final students = sync?.students;
  return money == null || students == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(
            title: 'تعديلات مقترحة',
            section: MdSection.money,
          ),
          body: AdjustmentsPage(money: money, students: students),
        );
}

Widget _registrations(BuildContext context) {
  final registrations = AppServices.of(context).sync?.registrations;
  return registrations == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(
            title: 'طلبات التسجيل',
            section: MdSection.people,
          ),
          body: RegistrationsPage(
            registrations: registrations,
            profile: AppServices.of(context).sync?.profile,
            groups: AppServices.of(context).sync?.groups,
            students: AppServices.of(context).sync?.students,
            templates: AppServices.of(context).sync?.templates,
            onConvert: (id) => context.push(registrationConvertRoute(id)),
          ),
        );
}

Widget _whatsappTemplates(BuildContext context) {
  final templates = AppServices.of(context).sync?.templates;
  return templates == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(
            title: 'نصوص الرسائل',
            section: MdSection.message,
          ),
          body: TemplatesPage(templates: templates),
        );
}

Widget _sendCenter(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final students = sync?.students;
  final groups = sync?.groups;
  return students == null || groups == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(
            title: 'رسائل واتساب',
            section: MdSection.message,
          ),
          body: SendCenterPage(
            students: students,
            groups: groups,
            attendance: sync?.attendance,
            homework: sync?.homework,
            money: sync?.money,
            accessCodes: AppServices.of(context).accessCodes,
          ),
        );
}

/// An unknown `to` opens the round for a group, which sends nothing until a group and a text are chosen.
Widget _sendRound(BuildContext context, Map<String, String> query) {
  final services = AppServices.of(context);
  final sync = services.sync;
  final templates = sync?.templates;
  final students = sync?.students;
  final groups = sync?.groups;
  final profile = sync?.profile;
  final to = SendTo.values.asNameMap()[query['to']] ?? SendTo.group;
  final missing = switch (to) {
    SendTo.absent => sync?.attendance == null,
    SendTo.homework => sync?.homework == null,
    SendTo.owing => sync?.money == null,
    SendTo.codes || SendTo.consent => services.accessCodes == null,
    SendTo.results =>
      sync?.exams == null || sync?.examResults == null || query['exam'] == null,
    SendTo.report => sync?.followUp == null || sync?.attendance == null,
    SendTo.group => false,
  };
  return templates == null ||
          students == null ||
          groups == null ||
          profile == null ||
          missing
      ? const _SyncUnavailable()
      : SendRoundPage(
          to: to,
          templates: templates,
          students: students,
          groups: groups,
          profile: profile,
          attendance: sync?.attendance,
          homework: sync?.homework,
          classes: sync?.classes,
          money: sync?.money,
          accessCodes: services.accessCodes,
          exams: sync?.exams,
          results: sync?.examResults,
          followUp: sync?.followUp,
          examId: query['exam'],
          groupId: query['group'],
          date: query['date'],
          month: query['month'],
          onPayTo: () => context.push<void>(kPayToRoute),
        );
}

Widget _convertRegistration(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final registrations = sync?.registrations;
  final students = sync?.students;
  return registrations == null || students == null
      ? const _SyncUnavailable()
      : ConvertRegistrationPage(
          registrations: registrations,
          students: students,
          groups: sync?.groups,
          profile: sync?.profile,
          registrationId: id,
          planPreflight: () =>
              planPreflight(AppServices.of(context).billing, 'student'),
        );
}

Widget _subscription(BuildContext context) {
  final billing = AppServices.of(context).billing;
  return billing == null
      ? const _SyncUnavailable()
      : SubscriptionPage(billing: billing);
}

Widget _staffList(BuildContext context) {
  final staff = AppServices.of(context).staff;
  return staff == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(title: 'المساعدين'),
          body: StaffListPage(
            staff: staff,
            onAdd: () => context.push<void>(kStaffNewRoute),
            onEdit: (id) => context.push<void>(staffEditRoute(id)),
          ),
        );
}

Widget _activity(BuildContext context, String? who) {
  final services = AppServices.of(context);
  final staff = services.staff;
  return staff == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(title: 'مين عمل إيه'),
          body: WhoDidWhatPage(
            key: ValueKey(who),
            staff: staff,
            profile: services.sync?.profile,
            who: who,
            onOpen: (route) => context.push<void>(route),
          ),
        );
}

Widget _staffForm(BuildContext context, String? id) {
  final staff = AppServices.of(context).staff;
  return staff == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: MdAppBar(title: id == null ? 'إضافة مساعد' : 'تعديل المساعد'),
          body: StaffFormPage(
            staff: staff,
            memberId: id,
            onActivity: id == null
                ? null
                : () => context.push<void>(activityOfRoute(id)),
          ),
        );
}

Widget _bankLessons(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final bank = sync?.questionBank;
  return bank == null
      ? const _SyncUnavailable()
      : LessonsPage(bank: bank, profile: sync?.profile);
}

Widget _bankQuestions(BuildContext context, {String? lessonId}) {
  final bank = AppServices.of(context).sync?.questionBank;
  return bank == null
      ? const _SyncUnavailable()
      : QuestionBankPage(bank: bank, lessonId: lessonId);
}

Widget _bankForm(BuildContext context, {String? questionId, String? lessonId}) {
  final sync = AppServices.of(context).sync;
  final bank = sync?.questionBank;
  return bank == null
      ? const _SyncUnavailable()
      : QuestionFormPage(
          bank: bank,
          profile: sync?.profile,
          questionId: questionId,
          lessonId: lessonId,
        );
}

Widget _examsList(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  return exams == null
      ? const _SyncUnavailable()
      : ExamsListPage(exams: exams, groups: sync?.groups);
}

Widget _examControl(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  return exams == null
      ? const _SyncUnavailable()
      : ExamControlPage(
          exams: exams,
          examId: id,
          groups: sync?.groups,
          prep: sync?.examPrep,
          lan: sync?.examControl,
          syncNow: sync?.controls?.syncNow,
          results: sync?.examResults,
        );
}

Widget _examLive(BuildContext context, String id) {
  final lan = AppServices.of(context).sync?.examControl;
  return lan == null
      ? const _SyncUnavailable()
      : LiveControlPage(cubit: lan, examId: id);
}

Widget _examForm(BuildContext context, String? id) {
  final services = AppServices.of(context);
  final sync = services.sync;
  final exams = sync?.exams;
  final groups = sync?.groups;
  final students = sync?.students;
  return exams == null || groups == null || students == null
      ? const _SyncUnavailable()
      : ExamFormPage(
          exams: exams,
          groups: groups,
          students: students,
          staff: services.staff,
          profile: sync?.profile,
          examId: id,
          onCreated: (examId, mode) {
            final router = GoRouter.of(context);
            if (mode == ExamMode.marks) {
              router.pushReplacement(examPaperRoute(examId));
            } else {
              // The exam's page waits under its questions.
              router
                ..pushReplacement(examRoute(examId))
                ..push(examQuestionsRoute(examId));
            }
          },
        );
}

Widget _examQuestions(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  final bank = sync?.questionBank;
  return exams == null || bank == null
      ? const _SyncUnavailable()
      : ExamQuestionsPicker(
          exams: exams,
          bank: bank,
          examId: id,
          files: sync?.examFiles,
        );
}

Widget _examResults(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  final results = sync?.examResults;
  return exams == null || results == null
      ? const _SyncUnavailable()
      : ResultsPage(
          exams: exams,
          results: results,
          examId: id,
          students: sync?.students,
          profile: sync?.profile,
        );
}

Widget _examResult(BuildContext context, String id, String studentId) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  final results = sync?.examResults;
  return exams == null || results == null
      ? const _SyncUnavailable()
      : ResultDetailPage(
          exams: exams,
          results: results,
          examId: id,
          studentId: studentId,
          students: sync?.students,
          files: sync?.examFiles,
        );
}

Widget _examPaper(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  final results = sync?.examResults;
  final students = sync?.students;
  return exams == null || results == null || students == null
      ? const _SyncUnavailable()
      : PaperEntryPage(
          exams: exams,
          results: results,
          students: students,
          examId: id,
        );
}

Widget _examPaperSheet(BuildContext context, String id, String studentId) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  final results = sync?.examResults;
  final files = sync?.examFiles;
  return exams == null || results == null || files == null
      ? const _SyncUnavailable()
      : PaperSheetPage(
          exams: exams,
          results: results,
          files: files,
          examId: id,
          studentId: studentId,
          students: sync?.students,
        );
}

/// The exam on paper as the print and the camera pages need it; null while the phone's data is not open.
Future<ExamPaperKit> Function()? _paperKit(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  final files = sync?.examFiles;
  final students = sync?.students;
  final profile = sync?.profile;
  return exams == null || files == null || students == null || profile == null
      ? null
      : () => loadPaperKit(
          examId: id,
          exams: exams,
          files: files,
          students: students,
          profile: profile,
          groups: sync?.groups,
        );
}

Widget _examPrint(BuildContext context, String id) {
  final load = _paperKit(context, id);
  return load == null
      ? const _SyncUnavailable()
      : PrintExamPage(
          examId: id,
          load: load,
          files: AppServices.of(context).sync!.examFiles!,
        );
}

Widget _examScan(BuildContext context, String id) {
  final load = _paperKit(context, id);
  final results = AppServices.of(context).sync?.examResults;
  return load == null || results == null
      ? const _SyncUnavailable()
      : ScanSheetsPage(
          load: load,
          results: results,
          camera: MobileSheetCamera.new,
        );
}

Widget _examEssays(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final exams = sync?.exams;
  final results = sync?.examResults;
  final files = sync?.examFiles;
  return exams == null || results == null || files == null
      ? const _SyncUnavailable()
      : EssayGradingPage(
          exams: exams,
          results: results,
          files: files,
          examId: id,
          students: sync?.students,
        );
}

/// [view] is a [ReportView] by name; the day without one.
Widget _report(BuildContext context, String? view) {
  final services = AppServices.of(context);
  final sync = services.sync;
  final money = sync?.money, cash = sync?.cash, expenses = sync?.expenses;
  return money == null || cash == null || expenses == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(title: 'التقارير', section: MdSection.money),
          body: ReportsPage(
            money: money,
            cash: cash,
            expenses: expenses,
            students: sync?.students,
            staff: services.staff,
            initial: ReportView.values.asNameMap()[view] ?? ReportView.day,
          ),
        );
}

Widget _calendar(BuildContext context) {
  final money = AppServices.of(context).sync?.money;
  return money == null
      ? const _SyncUnavailable()
      : BillingCalendarPage(money: money);
}

Widget _scan(BuildContext context, {String? fromGroupId}) {
  final services = AppServices.of(context);
  final sync = services.sync;
  final attendance = sync?.attendance;
  final students = sync?.students;
  return attendance == null || students == null
      ? const _SyncUnavailable()
      : ScanPage(
          attendance: attendance,
          resolver: ScanResolver(students),
          scannerFactory: services.scannerFactory ?? MobileQrScanner.new,
          students: students,
          groups: sync?.groups,
          classes: sync?.classes,
          money: sync?.money,
          profile: sync?.profile,
          fromGroupId: fromGroupId,
        );
}

Widget _groupForm(BuildContext context, String? id) {
  final sync = AppServices.of(context).sync;
  final groups = sync?.groups;
  // «أضف طلابها» is pressed after the form has closed, when its context is gone.
  final router = GoRouter.of(context);
  return groups == null
      ? const _SyncUnavailable()
      : GroupFormPage(
          groups: groups,
          profile: sync?.profile,
          groupId: id,
          planPreflight: () =>
              planPreflight(AppServices.of(context).billing, 'group'),
          onAddStudents: (groupId) =>
              router.push('/students/new?group=$groupId'),
          onDeleted: () => context.go('/groups'),
        );
}

Widget _group(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final groups = sync?.groups;
  return groups == null
      ? const _SyncUnavailable()
      : GroupPage(
          groups: groups,
          groupId: id,
          students: sync?.students,
          classes: sync?.classes,
          bank: sync?.questionBank,
        );
}

Widget _groupClasses(BuildContext context, String id) {
  final sync = AppServices.of(context).sync;
  final groups = sync?.groups;
  final classes = sync?.classes;
  return groups == null || classes == null
      ? const _SyncUnavailable()
      : GroupClassesPage(
          groups: groups,
          classes: classes,
          groupId: id,
          bank: sync?.questionBank,
        );
}

Widget _studentImport(BuildContext context, String? groupId) {
  final services = AppServices.of(context);
  final sync = services.sync;
  final students = sync?.students;
  return students == null
      ? const _SyncUnavailable()
      : StudentImportPage(
          students: students,
          groups: sync?.groups,
          profile: sync?.profile,
          groupId: groupId,
          room: () => studentRoom(services.billing),
        );
}

Widget _studentForm(BuildContext context, String? id, {String? groupId}) {
  final sync = AppServices.of(context).sync;
  final students = sync?.students;
  return students == null
      ? const _SyncUnavailable()
      : StudentFormPage(
          students: students,
          groups: sync?.groups,
          profile: sync?.profile,
          studentId: id,
          groupId: groupId,
          // It takes this page's place, so saving there goes back to the list.
          onImport: () => context.pushReplacement(
            Uri(
              path: '/students/import',
              queryParameters: groupId == null ? null : {'group': groupId},
            ).toString(),
          ),
          planPreflight: () =>
              planPreflight(AppServices.of(context).billing, 'student'),
        );
}

Widget _printCards(BuildContext context, String? studentId) {
  final services = AppServices.of(context);
  final sync = services.sync;
  final students = sync?.students;
  final profile = sync?.profile;
  return students == null || profile == null
      ? const _SyncUnavailable()
      : Scaffold(
          appBar: const MdAppBar(
            title: 'طباعة بطاقات الطلاب',
            section: MdSection.people,
          ),
          body: PrintCardsPage(
            students: students,
            groups: sync?.groups,
            profile: profile,
            accessCodes: services.accessCodes,
            rounds: sync?.templates,
            studentId: studentId,
          ),
        );
}

Widget _studentDetail(BuildContext context, String id, String? tab) {
  final services = AppServices.of(context);
  final sync = services.sync;
  final students = sync?.students;
  return students == null
      ? const _SyncUnavailable()
      : StudentDetailPage(
          // One student, one page state (its streams are opened once).
          key: ValueKey(id),
          students: students,
          studentId: id,
          tabs: kStudentTabs,
          tab: tab,
          groups: sync?.groups,
          attendance: sync?.attendance,
          homework: sync?.homework,
          money: sync?.money,
          examResults: sync?.examResults,
          exams: sync?.exams,
          accessCodes: services.accessCodes,
          profile: sync?.profile,
          followUp: sync?.followUp,
          classes: sync?.classes,
        );
}

/// The home tab; the shell's first branch. Tabs are switched with `go`, every
/// /more page is pushed (so Back returns to the home).
Widget _home(BuildContext context) {
  final sync = AppServices.of(context).sync;
  final groups = sync?.groups;
  final money = sync?.money;
  final attendance = sync?.attendance;
  final registrations = sync?.registrations;
  if (groups == null ||
      money == null ||
      attendance == null ||
      registrations == null) {
    return const _ComingSoon();
  }
  return HomePage(
    groups: groups,
    money: money,
    attendance: attendance,
    registrations: registrations,
    profile: sync?.profile,
    billingSummary: sync?.billingSummary,
    billing: AppServices.of(context).billing,
    followUp: sync?.followUp,
    classes: sync?.classes,
    bank: sync?.questionBank,
    // Pages are opened over the home page, tabs are switched to.
    onOpen: (route) => route.startsWith('/more/') || route == kFollowUpRoute
        ? context.push(route)
        : context.go(route),
  );
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => const Scaffold(
    backgroundColor: MdPalette.green,
    body: Center(
      child: MdMark(size: 112, color: MdPalette.paper, animate: true),
    ),
  );
}

/// `/sync` while no sync session exists (never an endless spinner).
class _SyncUnavailable extends StatelessWidget {
  const _SyncUnavailable();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const MdAppBar(title: 'حالة المزامنة'),
    body: Center(
      child: MdEmptyState(
        title: 'المزامنة مش متاحة دلوقتي',
        body: 'المزامنة هتشتغل بعد ما تسجّل الدخول.',
        action: MdButton(label: 'رجوع', onPressed: () => context.go('/home')),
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
        title: 'مقدرناش نفتح حسابك',
        body: 'حصلت مشكلة في قراية بيانات الدخول المحفوظة. مفيش حاجة اتمسحت.',
        action: MdButton(
          label: 'جرّب تاني',
          onPressed: () => context.read<AuthCubit>().start(),
        ),
      ),
    ),
  );
}
