import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mudarris_api/mudarris_api.dart';

import 'app/app.dart';
import 'app/di.dart';
import 'app/env.dart';
import 'app/sync_host.dart';
import 'data/repos/access_codes_repository.dart';
import 'data/repos/alerts_repository.dart';
import 'data/repos/staff_repository.dart';
import 'features/auth/auth_cubit.dart';
import 'features/shell/recovery_notice.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Env.assertReleaseSafe(isRelease: kReleaseMode);
  // `ar`, not `ar_EG`: Western digits in every NumberFormat/DateFormat.
  Intl.defaultLocale = 'ar';
  configureDependencies();
  final auth = getIt<AuthCubit>();
  // Restores the stored session; the router follows the state it ends in.
  auth.start();
  runApp(
    TeacherApp(
      router: getIt<GoRouter>(),
      auth: auth,
      sync: getIt<SyncHost>(),
      recovery: getIt<RecoveryNoticeSource>(),
      examFiles: getIt<ExamFilesApi>(),
      accessCodes: getIt<AccessCodesAccess>(),
      alerts: getIt<AlertsAccess>(),
      staff: getIt<StaffAccess>(),
    ),
  );
}
