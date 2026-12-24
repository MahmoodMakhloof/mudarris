import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/repos/access_codes_repository.dart';
import '../data/repos/alerts_repository.dart';
import '../data/repos/attendance_repository.dart';
import '../data/repos/billing_repository.dart';
import '../data/repos/cash_repository.dart';
import '../data/repos/classes_repository.dart';
import '../data/repos/exam_files_repository.dart';
import '../data/repos/exam_results_repository.dart';
import '../data/repos/exams_repository.dart';
import '../data/repos/expenses_repository.dart';
import '../data/repos/follow_up_repository.dart';
import '../data/repos/groups_repository.dart';
import '../data/repos/homework_repository.dart';
import '../data/repos/money_repository.dart';
import '../data/repos/profile_repository.dart';
import '../data/repos/question_bank_repository.dart';
import '../data/repos/registrations_repository.dart';
import '../data/repos/staff_repository.dart';
import '../data/repos/students_repository.dart';
import '../features/attendance/qr_scanner.dart';
import '../features/auth/auth_cubit.dart';
import '../features/exam_server/data/exam_prep_service.dart';
import '../features/exam_server/presentation/exam_server_bloc.dart';
import '../features/shell/recovery_notice.dart';
import '../features/sync/sync_controls.dart';
import '../features/whatsapp/templates_repository.dart';
import '../l10n/gen/app_localizations.dart';
import 'lifecycle_host.dart';
import 'sync_host.dart';

/// What pages need besides the [AuthCubit]: the sync layer and the recovery
/// notice source. Both are optional so a page can be shown without them.
class AppServices extends InheritedWidget {
  const AppServices({
    super.key,
    required this.sync,
    required this.recovery,
    this.examFiles,
    this.account,
    this.accessCodes,
    this.alerts,
    this.staff,
    this.billing,
    this.scannerFactory,
    required super.child,
  });

  final SyncAccess? sync;
  final RecoveryNoticeSource? recovery;

  /// The exam-files API (LAN secret page); null in tests without a network.
  final ExamFilesApi? examFiles;

  /// The copy of the data and the request to be erased (online); null in tests without a network.
  final AccountApi? account;

  /// Family access codes (online); null in tests without a network.
  final AccessCodesAccess? accessCodes;

  /// Staff alerts (online); null in tests without a network.
  final AlertsAccess? alerts;

  /// Staff management (online); null in tests without a network.
  final StaffAccess? staff;

  /// Subscription and plans (online); null in tests without a network.
  final BillingAccess? billing;

  /// The camera behind the door scanner; the real camera when null.
  final QrScannerFactory? scannerFactory;

  static AppServices of(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<AppServices>();
    return s ??
        const AppServices(sync: null, recovery: null, child: SizedBox.shrink());
  }

  @override
  bool updateShouldNotify(AppServices old) =>
      sync != old.sync ||
      recovery != old.recovery ||
      examFiles != old.examFiles ||
      account != old.account ||
      accessCodes != old.accessCodes ||
      alerts != old.alerts ||
      staff != old.staff ||
      billing != old.billing ||
      scannerFactory != old.scannerFactory;
}

class _NoSync implements SyncAccess {
  const _NoSync();

  @override
  SyncControls? get controls => null;
  @override
  ProfileAccess? get profile => null;
  @override
  GroupsAccess? get groups => null;
  @override
  StudentsAccess? get students => null;
  @override
  AttendanceAccess? get attendance => null;
  @override
  HomeworkAccess? get homework => null;
  @override
  ClassesAccess? get classes => null;
  @override
  MoneyAccess? get money => null;
  @override
  CashAccess? get cash => null;
  @override
  ExpensesAccess? get expenses => null;
  @override
  RegistrationsAccess? get registrations => null;
  @override
  BillingSummaryAccess? get billingSummary => null;
  @override
  TemplatesAccess? get templates => null;
  @override
  FollowUpAccess? get followUp => null;
  @override
  QuestionBankAccess? get questionBank => null;
  @override
  ExamsAccess? get exams => null;
  @override
  ExamResultsAccess? get examResults => null;
  @override
  ExamFilesAccess? get examFiles => null;
  @override
  ExamServerCubit? get examControl => null;
  @override
  ExamPrepService? get examPrep => null;
  @override
  void onPaused() {}
  @override
  void onResumed() {}
}

/// Root widget: Arabic first (RTL comes from the `ar` locale), brand theme in
/// light and dark following the system setting.
///
/// Numbers use Western digits: the locale is `ar`, never `ar_EG` (P0-DIGITS).
class TeacherApp extends StatelessWidget {
  const TeacherApp({
    super.key,
    required this.router,
    this.auth,
    this.sync,
    this.recovery,
    this.examFiles,
    this.account,
    this.accessCodes,
    this.alerts,
    this.staff,
    this.billing,
    this.scannerFactory,
    this.updates,
  });

  final GoRouter router;
  final AuthCubit? auth;
  final SyncAccess? sync;
  final RecoveryNoticeSource? recovery;
  final ExamFilesApi? examFiles;
  final AccountApi? account;
  final AccessCodesAccess? accessCodes;
  final AlertsAccess? alerts;
  final StaffAccess? staff;
  final BillingAccess? billing;
  final QrScannerFactory? scannerFactory;

  /// Tells the home page when a newer version is out; none in tests.
  final AppUpdates? updates;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      locale: const Locale('ar'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: MdTheme.light(),
      darkTheme: MdTheme.dark(),
      themeMode: ThemeMode.system,
      builder: (context, child) {
        Widget w = MdSystemBars(child: child ?? const SizedBox.shrink());
        final a = auth;
        if (a != null) {
          w = BlocProvider<AuthCubit>.value(
            value: a,
            child: LifecycleHost(
              auth: a,
              sync: sync ?? const _NoSync(),
              child: w,
            ),
          );
        }
        final u = updates;
        if (u != null) {
          w = AppUpdateScope(
            updates: u,
            open: (page) => unawaited(
              launchUrl(page, mode: LaunchMode.externalApplication),
            ),
            child: w,
          );
        }
        return AppServices(
          sync: sync,
          recovery: recovery,
          examFiles: examFiles,
          account: account,
          accessCodes: accessCodes,
          alerts: alerts,
          staff: staff,
          billing: billing,
          scannerFactory: scannerFactory,
          child: w,
        );
      },
    );
  }
}
