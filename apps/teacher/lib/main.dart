import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'app/app.dart';
import 'app/di.dart';
import 'app/env.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Env.assertReleaseSafe(isRelease: kReleaseMode);
  // `ar`, not `ar_EG`: Western digits in every NumberFormat/DateFormat.
  Intl.defaultLocale = 'ar';
  configureDependencies();
  runApp(TeacherApp(router: getIt<GoRouter>()));
}
