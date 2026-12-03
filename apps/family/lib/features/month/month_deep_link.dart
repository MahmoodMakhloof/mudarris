import 'package:flutter/widgets.dart';

/// The month a notification deep link asked a month tab to open on. The shell
/// provides it only for the tab it opened first; a tab opened later starts on
/// the server's current month.
class MonthDeepLink extends InheritedWidget {
  const MonthDeepLink({super.key, required this.month, required super.child});

  final String? month;

  /// Read once, in `initState` (no dependency is registered).
  static String? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MonthDeepLink>()?.month;

  @override
  bool updateShouldNotify(MonthDeepLink old) => false;
}
