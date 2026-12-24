import 'package:flutter/widgets.dart';

import 'shell_cubit.dart';

/// What a tab can ask of the shell around it: another tab, or the pages about the teacher and the classes. Null outside the
/// shell.
class ShellLinks extends InheritedWidget {
  const ShellLinks({
    super.key,
    required this.openTab,
    required this.openTeacher,
    required this.openClasses,
    required super.child,
  });

  final ValueChanged<ShellTab> openTab;
  final VoidCallback openTeacher;
  final VoidCallback openClasses;

  static ShellLinks? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellLinks>();

  @override
  bool updateShouldNotify(ShellLinks old) => false;
}
