import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';

import '../core/paper_image_loader.dart';
import '../core/url_opener.dart';
import '../data/app_lifecycle_refresher.dart';
import '../data/child_groups.dart';
import '../data/consents.dart';
import '../data/db.dart';
import '../data/etag_cache.dart';
import '../data/expired_keys.dart';
import '../data/family_read_repository.dart';
import '../data/invite_link_repository.dart';
import '../data/keyring_store.dart';
import '../data/push_registrar.dart';
import '../data/push_unregister_queue.dart';
import '../data/recovery_notice.dart';
import '../data/scope_recheck.dart';
import '../features/code_entry/redeem_cubit.dart';
import '../features/lan_exam/lan_client.dart';
import '../features/lan_exam/lan_credentials_store.dart';
import '../features/lan_exam/lan_cubit.dart';
import '../features/lan_exam/lan_discovery.dart';
import '../features/notifications/unseen_totals.dart';
import '../features/shell/shell_cubit.dart';
import '../platform/device_name.dart';
import '../platform/push.dart';
import '../platform/push_platform.dart';
import '../platform/wifi_binder.dart';
import 'env.dart';
import 'router.dart';

/// Service locator, wired by hand (no codegen).
final GetIt getIt = GetIt.instance;

/// The production graph. Idempotent. Tests pass fakes for the edges: the DB
/// opener, secure storage, the HTTP client and the base URL.
Future<void> configureDependencies({
  DbOpener? opener,
  SecureKv? secureKv,
  http.Client? httpClient,
  http.Client? lanHttpClient,
  String? apiBaseUrl,
  Future<String?> Function()? deviceName,
  UrlOpener? urlOpener,
  PaperImageLoader? paperImages,
  FirebaseFacade? firebase,
  LocalNotifier? localNotifier,
  FirebaseConfig? pushConfig,
  WifiBinder? wifiBinder,
}) async {
  if (getIt.isRegistered<GoRouter>()) return;
  final kv = secureKv ?? FlutterSecureKv();
  final dbOpener = opener ?? SqlCipherDbOpener(FlutterSecureKeyStore(kv));
  final opened = await openFamilyDb(dbOpener);
  final db = opened.db;
  final api = FamilyApi(
    ApiClient(
      baseUrl: Uri.parse(apiBaseUrl ?? Env.apiBaseUrl),
      http: httpClient ?? http.Client(),
    ),
  );
  final keyring = KeyringStore(db, kv);
  final groups = ChildGroups(db);
  // Removed keys whose push DELETE has not been answered yet (and, after a
  // database recovery, every old token that no row can match any more): sent
  // again on each app open until the server answers or says 401.
  final unregister = PushUnregisterQueue(kv: kv, api: api);
  final reads = FamilyReadRepository(
    api: api,
    keyring: keyring,
    cache: EtagCache(db),
    unregister: unregister,
  );
  final scopeRecheck = ScopeRechecker(keyring: keyring, api: api);
  final visible = VisibleRoutes();
  final lanStore = LanCredentialsStore(db: db, api: api, keyring: keyring);
  final lanClient = LanClient(
    http: lanHttpClient ?? http.Client(),
    store: lanStore,
    deviceId: LanDeviceId(kv),
  );
  final lanDiscovery = LanDiscovery();
  // The phone is online now (it will not be on the teacher's hotspot).
  unawaited(lanStore.refreshAll());
  unawaited(() async {
    try {
      if (opened.recoveredFromUnreadable) await unregister.adoptOrphans();
    } catch (_) {}
    await unregister.flush();
  }());
  // Optional FCM: with no defines `init()` is a no-op and Firebase never runs.
  final push = FamilyPush(
    firebase: firebase ?? PlatformFirebase(),
    local: localNotifier ?? PlatformLocalNotifier(),
    keyring: keyring,
    api: api,
    reads: reads,
    visible: visible,
    db: db,
    config: pushConfig ?? FirebaseConfig.fromEnv(),
    isForeground: () =>
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
  );
  final notice = RecoveryNotice(opened);
  await notice.init();

  getIt
    // `opened.recoveredFromUnreadable` drives the one-time re-scan notice.
    ..registerSingleton<FamilyDbResult>(opened)
    ..registerSingleton<RecoveryNotice>(notice)
    ..registerSingleton<Database>(db)
    ..registerSingleton<FamilyApi>(api)
    ..registerSingleton<KeyringStore>(keyring)
    ..registerSingleton<ChildGroups>(groups)
    ..registerSingleton<ScopeRechecker>(
      scopeRecheck,
      dispose: (s) => s.dispose(),
    )
    ..registerSingleton<PushUnregisterQueue>(unregister)
    ..registerSingleton<FamilyPush>(push, dispose: (p) => p.dispose())
    ..registerSingleton<PushRegistrar>(push)
    ..registerSingleton<FamilyReadRepository>(reads)
    ..registerSingleton<InviteLinkRepository>(
      InviteLinkRepository(api: api, keyring: keyring, cache: EtagCache(db)),
    )
    ..registerSingleton<Consents>(Consents(api: api, keyring: keyring))
    ..registerSingleton<ExpiredKeyNotices>(
      ExpiredKeyNotices(reads.dropped),
      dispose: (n) => n.dispose(),
    )
    ..registerSingleton<UrlOpener>(urlOpener ?? const UrlLauncherOpener())
    ..registerSingleton<PaperImageLoader>(
      paperImages ?? HttpPaperImageLoader(null),
    )
    ..registerSingleton<UnseenTotals>(
      UnseenTotals(reads: reads, keyring: keyring),
      dispose: (u) => u.dispose(),
    )
    ..registerSingleton<VisibleRoutes>(visible)
    ..registerSingleton<AppLifecycleRefresher>(
      AppLifecycleRefresher(reads, keyring, visible),
    )
    ..registerSingleton<LanCredentialsStore>(lanStore)
    ..registerFactory<LanCubit>(
      () => LanCubit(
        discovery: lanDiscovery,
        store: lanStore,
        client: lanClient,
        keyring: keyring,
        wifi: wifiBinder ?? ChannelWifiBinder(),
      ),
    )
    ..registerFactory<RedeemCubit>(
      () => RedeemCubit(
        api: api,
        keyring: keyring,
        groups: groups,
        deviceName: deviceName ?? androidDeviceName,
        push: push,
        lan: lanStore,
        unregister: unregister,
      ),
    )
    ..registerFactory<ShellCubit>(
      () => ShellCubit(
        groups: groups,
        keyring: keyring,
        reads: reads,
        api: api,
        scope: scopeRecheck,
      ),
    )
    ..registerSingleton<GoRouter>(buildRouter(child: await groups.toOpen()));
  final router = getIt<GoRouter>();
  push.onLink = (l) => router.push(l.location, extra: l.extra);
}

/// Test helper: forget every registration.
Future<void> resetDependencies() => getIt.reset();
