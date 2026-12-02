import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/l10n/gen/app_localizations.dart';

/// [child] under the app's locale, theme and an [AuthCubit].
Widget wrapApp(AuthCubit cubit, Widget child) => MaterialApp(
  locale: const Locale('ar'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: MdTheme.light(),
  home: BlocProvider<AuthCubit>.value(
    value: cubit,
    child: Scaffold(body: child),
  ),
);
