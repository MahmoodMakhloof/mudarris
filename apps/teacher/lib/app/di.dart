import 'package:flutter/services.dart' show rootBundle;
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../data/db/db_opener.dart';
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
import '../data/secure/secure_key_store.dart';
import '../data/secure/secure_kv.dart';
import '../data/session/pin_lock.dart';
import '../data/session/session_store.dart';
import '../data/session/token_manager.dart';
import '../data/sync/command_specs.dart';
import '../data/sync/feed_applier.dart';
import '../data/sync/outbox.dart';
import '../data/sync/photo_upload_queue.dart';
import '../data/sync/sync_coordinator.dart';
import '../data/sync/sync_engine.dart';
import '../features/auth/auth_cubit.dart';
import '../features/exam_server/data/exam_prep_service.dart';
import '../features/exam_server/data/exam_server.dart';
import '../features/exam_server/data/lan_secret_store.dart';
import '../features/exam_server/data/submission_sink.dart';
import '../features/exam_server/presentation/exam_server_bloc.dart';
import '../features/shell/recovery_notice.dart';
import '../features/sync/sync_controls.dart';
import '../features/whatsapp/templates_repository.dart';
import '../platform/device_name.dart';
import '../platform/exam_foreground.dart';
import '../platform/push.dart';
import 'env.dart';
import 'router.dart';
import 'sync_host.dart';

/// Service locator, wired by hand (no codegen).
final GetIt getIt = GetIt.instance;

/// Everything sync needs for one tenant database: the [Outbox], engine, feed
/// applier, [SyncCoordinator] and the [SyncControls] the shell and the status
/// page use. The coordinator is not started here: [SyncHost] binds it to the auth
/// state (`bindReady`).
///
/// [socket] is null in tests that have no network; photos are uploaded only when
/// both [examFiles] and [putClient] are given.
SyncSession buildSyncSession(
  Database db, {
  required SyncApi api,
  ExamFilesApi? examFiles,
  ProfileApi? profileApi,
  ReportsApi? reportsApi,
  http.Client? putClient,
  SyncSocket? socket,
  Map<String, CommandSpec>? specs,
  Duration pollInterval = const Duration(seconds: 60),
  String? tenantId,
  SecureKv? kv,
}) {
  final outbox = Outbox(db, specs: specs);
  final photos = examFiles != null && putClient != null
      ? PhotoUploadQueue(db: db, api: examFiles, putClient: putClient)
      : null;
  // The LAN exam server and its prep step (Task 30); only with a network layer,
  // a tenant and secure storage. The server reads exam files only from the cache.
  final examFilesRepo = examFiles == null || putClient == null
      ? null
      : ExamFilesRepository(
          db: db,
          remote: ApiExamFilesRemote(examFiles),
          client: putClient,
        );
  final lan = examFilesRepo == null || tenantId == null || kv == null
      ? null
      : (
          server: ExamServer(
            db: db,
            outbox: outbox,
            files: examFilesRepo,
            secretStore: (t) => LanSecretStore(kv, t),
            loadAsset: rootBundle.loadString,
            loadBytes: rootBundle.load,
            sink: SubmissionSink(db: db, outbox: outbox),
          ),
          prep: ExamPrepService(
            db: db,
            files: examFilesRepo,
            secrets: ApiLanSecretFetcher(examFiles!),
            store: LanSecretStore(kv, tenantId),
          ),
        );
  final engine = SyncEngine(outbox: outbox, db: db, api: api, photos: photos);
  final applier = FeedApplier(db: db, api: api, outbox: outbox);
  final coordinator = SyncCoordinator.forSession(
    engine: engine,
    applier: applier,
    socket: socket,
    pollInterval: pollInterval,
  );
  final examsRepo = ExamsRepository(
    db: db,
    outbox: outbox,
    changes: coordinator.status.map((_) {}),
  );
  // The control cubit owns the server's callbacks for the whole session; the
  // foreground notification follows it (Android keeps the server alive).
  final examControl = lan == null
      ? null
      : ExamServerCubit(server: lan.server, exams: examsRepo);
  final foreground = examControl == null
      ? null
      : (ExamForegroundCoordinator(
          cubit: examControl,
          backend: FlutterForegroundBackend(),
        )..start());
  final profileRepo = ProfileRepository(
    db: db,
    outbox: outbox,
    api: profileApi,
    changes: coordinator.status.map((_) {}),
  );
  return SyncSession(
    db: db,
    outbox: outbox,
    // `changes` = every coordinator status publish (after a pull or a flush), so
    // watch() sees feed pulls; watch() de-duplicates unchanged rows.
    profile: profileRepo,
    groups: GroupsRepository(
      db: db,
      outbox: outbox,
      changes: coordinator.status.map((_) {}),
    ),
    students: StudentsRepository(
      db: db,
      outbox: outbox,
      changes: coordinator.status.map((_) {}),
    ),
    attendance: AttendanceRepository(
      db: db,
      outbox: outbox,
      profile: profileRepo,
      changes: coordinator.status.map((_) {}),
    ),
    homework: HomeworkRepository(
      db: db,
      outbox: outbox,
      profile: profileRepo,
      changes: coordinator.status.map((_) {}),
    ),
    classes: ClassesRepository(
      db: db,
      outbox: outbox,
      profile: profileRepo,
      changes: coordinator.status.map((_) {}),
    ),
    cash: CashRepository(
      db: db,
      profile: profileRepo,
      changes: coordinator.status.map((_) {}),
    ),
    expenses: ExpensesRepository(
      db: db,
      outbox: outbox,
      profile: profileRepo,
      changes: coordinator.status.map((_) {}),
    ),
    money: MoneyRepository(
      db: db,
      outbox: outbox,
      profile: profileRepo,
      reports: reportsApi,
      changes: coordinator.status.map((_) {}),
    ),
    registrations: RegistrationsRepository(
      db: db,
      outbox: outbox,
      changes: coordinator.status.map((_) {}),
    ),
    billingSummary: BillingSummaryRepository(
      db: db,
      changes: coordinator.status.map((_) {}),
    ),
    templates: TemplatesRepository(db: db),
    followUp: FollowUpRepository(db: db),
    questionBank: QuestionBankRepository(
      db: db,
      outbox: outbox,
      changes: coordinator.status.map((_) {}),
      imageUrls: examFiles == null ? null : ExamFilesBankUrls(examFiles),
      putClient: putClient,
    ),
    exams: examsRepo,
    examResults: ExamResultsRepository(
      db: db,
      outbox: outbox,
      remote: examFiles == null ? null : ApiExamFilesRemote(examFiles),
      changes: coordinator.status.map((_) {}),
    ),
    examFiles: examFilesRepo,
    examServer: lan?.server,
    examPrep: lan?.prep,
    examControl: examControl,
    coordinator: coordinator,
    controls: DbSyncControls(
      db: db,
      outbox: outbox,
      readStatus: engine.currentStatus,
      statuses: coordinator.status,
      syncNow: coordinator.syncNow,
      refreshStatus: engine.refreshStatus,
    ),
    onDispose: () async {
      await foreground?.dispose();
      await examControl?.close();
      await lan?.server.stop();
      await engine.dispose();
    },
  );
}

/// The production graph. Idempotent.
void configureDependencies() {
  if (getIt.isRegistered<GoRouter>()) return;

  final base = Uri.parse(Env.apiBaseUrl);
  final httpClient = http.Client();
  final kv = FlutterSecureKv();
  final session = SessionStore(kv);
  final clients = StaffClients.build(
    baseUrl: base,
    http: httpClient,
    store: session,
  );
  final opener = SqlCipherDbOpener(FlutterSecureKeyStore(kv));

  final auth = AuthCubit(
    clients: clients,
    session: session,
    pin: PinLock(kv),
    openDb: (tenantId) => openTenantDb(opener, tenantId),
    deviceName: androidDeviceName,
    // The outbox the session layer counts and force-drops (P3-6, P3-22).
    outboxFor: (db) => Outbox(db),
    clearLanSecret: (tenantId) => LanSecretStore(kv, tenantId).clear(),
  );

  final sync = SyncHost(
    auth: auth,
    build: (db) => buildSyncSession(
      db,
      tenantId: switch (auth.state) {
        AuthReady(:final tenant) => tenant.id,
        _ => null,
      },
      kv: kv,
      api: SyncApi(clients.api),
      examFiles: ExamFilesApi(clients.api),
      profileApi: ProfileApi(clients.api),
      reportsApi: ReportsApi(clients.api),
      putClient: httpClient,
      socket: SyncSocket.forStaff(apiBaseUrl: base, tokens: clients.tokens),
    ),
  );

  getIt
    ..registerSingleton<AuthCubit>(auth)
    ..registerSingleton<SyncHost>(sync)
    ..registerSingleton<ExamFilesApi>(ExamFilesApi(clients.api))
    ..registerSingleton<AccountApi>(AccountApi(clients.api))
    ..registerSingleton<AccessCodesAccess>(
      AccessCodesRepository(
        AccessCodesApi(clients.api),
        ConsentApi(clients.api),
      ),
    )
    ..registerSingleton<AlertsAccess>(AlertsRepository(AlertsApi(clients.api)))
    ..registerSingleton<StaffAccess>(
      StaffRepository(StaffApi(clients.api), ActivityApi(clients.api)),
    )
    ..registerSingleton<BillingAccess>(
      BillingRepository(
        BillingApi(clients.api),
        cached: () async => sync.billingSummary?.read(),
      ),
    )
    ..registerSingleton<RecoveryNoticeSource>(
      DbRecoveryNoticeStore(() => auth.database),
    )
    ..registerSingleton<GoRouter>(buildRouter(auth: auth))
    ..registerSingleton<StaffPush>(
      StaffPush(
        firebase: RealFirebaseFacade(),
        notifier: LocalPushNotifier(),
        seen: LocalPrefsSeenStore(() => auth.database),
        registerToken: (token) async {
          await session.setPushToken(token);
          await clients.devices.putPushToken(
            token,
            deviceName: await androidDeviceName(),
          );
        },
        openRoute: (route) => getIt<GoRouter>().go(route),
      ),
    );
}
