import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import 'router.dart';

/// Service locator, wired by hand (no codegen).
final GetIt getIt = GetIt.instance;

/// The production graph. Idempotent.
void configureDependencies() {
  if (getIt.isRegistered<GoRouter>()) return;
  getIt.registerSingleton<GoRouter>(buildRouter());
}
