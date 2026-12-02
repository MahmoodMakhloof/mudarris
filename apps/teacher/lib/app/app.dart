import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../l10n/gen/app_localizations.dart';

/// Root widget: Arabic first (RTL comes from the `ar` locale), brand theme in
/// light and dark following the system setting.
///
/// Numbers use Western digits: the locale is `ar`, never `ar_EG` (P0-DIGITS).
class TeacherApp extends StatelessWidget {
  const TeacherApp({super.key, required this.router});

  final GoRouter router;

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
    );
  }
}
