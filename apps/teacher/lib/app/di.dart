import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import 'router.dart';

/// Service locator, wired by hand (no codegen).
final GetIt getIt = GetIt.instance;

/// Minimal wiring (ruling P3-19): only the stub router. Task 15 replaces this
/// with the real graph (API client, session, database, sync).
void configureDependencies() {
  if (!getIt.isRegistered<GoRouter>()) {
    getIt.registerSingleton<GoRouter>(buildRouter());
  }
}
