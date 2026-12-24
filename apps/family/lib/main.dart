import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mudarris_kit/mudarris_kit.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' show getDatabasesPath;

import 'app/app.dart';
import 'app/di.dart';
import 'app/env.dart';
import 'app/startup.dart';
import 'data/app_lifecycle_refresher.dart';
import 'data/local_reset.dart';
import 'data/secure.dart';
import 'platform/push.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Env.assertReleaseSafe(isRelease: kReleaseMode);
  trustServerAuthority();
  // `ar`, not `ar_EG`: Western digits in every NumberFormat/DateFormat.
  Intl.defaultLocale = 'ar';
  // A startup failure (a corrupt or unreadable key, a keystore or database
  // open error) shows the recovery screen instead of crashing in a loop.
  runApp(
    StartupGate(
      init: _init,
      resetLocalData: _resetLocalData,
      app: () => FamilyApp(
        router: getIt<GoRouter>(),
        updates: AppUpdates(
          app: 'family',
          build: Env.appBuild,
          site: Uri.parse(Env.apiBaseUrl),
        ),
      ),
    ),
  );
}

Future<void> _init() async {
  // A retry after a failed attempt (or after a reset) starts from nothing.
  await resetDependencies();
  await configureDependencies();
  getIt<AppLifecycleRefresher>().attach();
  // Optional push: false and inert without Firebase defines. Never blocks start.
  unawaited(getIt<FamilyPush>().init().catchError((Object _) => false));
}

Future<void> _resetLocalData() async {
  await resetDependencies();
  await resetFamilyLocalData(
    kv: FlutterSecureKv(),
    databasePath: await getDatabasesPath(),
  );
}
