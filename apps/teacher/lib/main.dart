import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import 'app/app.dart';
import 'app/di.dart';
import 'app/env.dart';
import 'app/sync_host.dart';
import 'data/repos/access_codes_repository.dart';
import 'data/repos/alerts_repository.dart';
import 'data/repos/billing_repository.dart';
import 'data/repos/staff_repository.dart';
import 'features/auth/auth_cubit.dart';
import 'features/shell/recovery_notice.dart';
import 'platform/push.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Env.assertReleaseSafe(isRelease: kReleaseMode);
  trustServerAuthority();
  // `ar`, not `ar_EG`: Western digits in every NumberFormat/DateFormat.
  Intl.defaultLocale = 'ar';
  configureDependencies();
  final auth = getIt<AuthCubit>();
  // Restores the stored session; the router follows the state it ends in.
  auth.start();
  _startStaffPush(auth, getIt<StaffPush>());
  runApp(
    TeacherApp(
      router: getIt<GoRouter>(),
      auth: auth,
      sync: getIt<SyncHost>(),
      recovery: getIt<RecoveryNoticeSource>(),
      examFiles: getIt<ExamFilesApi>(),
      account: getIt<AccountApi>(),
      accessCodes: getIt<AccessCodesAccess>(),
      alerts: getIt<AlertsAccess>(),
      staff: getIt<StaffAccess>(),
      billing: getIt<BillingAccess>(),
      updates: AppUpdates(
        app: 'teacher',
        build: Env.appBuild,
        site: Uri.parse(Env.webBaseUrl),
      ),
    ),
  );
}

/// The optional staff push: a no-op (Firebase untouched) unless the FCM_*
/// defines were supplied. Registers the device token after every login.
void _startStaffPush(AuthCubit auth, StaffPush push) {
  unawaited(
    push
        .init()
        .then((on) {
          if (!on) return;
          if (auth.state is AuthReady) unawaited(push.onLogin());
          auth.stream
              .where((s) => s is AuthReady)
              .distinct((a, b) => identical(a, b))
              .listen((_) => unawaited(push.onLogin()));
        })
        .catchError((Object _) {
          // Push is optional; a Firebase failure must never stop the app.
        }),
  );
}
