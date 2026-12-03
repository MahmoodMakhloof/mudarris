import 'package:flutter/material.dart';

import '../../data/keyring_store.dart';
import '../attendance/attendance_tab.dart';
import '../home/home_tab.dart' as home;
import '../homework/homework_tab.dart';
import 'shell_cubit.dart';

/// The shell's tab builder: attendance and homework here, the rest as built so
/// far (home real, later tabs placeholders).
Widget familyTabBuilder(BuildContext context, ShellTab tab, KeyEntry entry) =>
    switch (tab) {
      ShellTab.attendance => attendanceTab(entry),
      ShellTab.homework => homeworkTab(entry),
      _ => home.familyTabBuilder(context, tab, entry),
    };
