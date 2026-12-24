import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/gen/app_localizations.dart';

/// Root widget: Arabic first (RTL comes from the `ar` locale), brand theme in
/// light and dark following the system setting.
///
/// Numbers use Western digits: the locale is `ar`, never `ar_EG` (P0-DIGITS).
class FamilyApp extends StatelessWidget {
  const FamilyApp({super.key, required this.router, this.updates});

  final GoRouter router;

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
        final page = MdSystemBars(child: child ?? const SizedBox.shrink());
        final u = updates;
        if (u == null) return page;
        return AppUpdateScope(
          updates: u,
          open: (page) =>
              unawaited(launchUrl(page, mode: LaunchMode.externalApplication)),
          child: page,
        );
      },
    );
  }
}
