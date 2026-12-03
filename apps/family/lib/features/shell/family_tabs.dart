import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/keyring_store.dart';
import '../attendance/attendance_tab.dart';
import '../exams/exams_page.dart';
import '../home/home_tab.dart' as home;
import '../homework/homework_tab.dart';
import '../money/money_page.dart';
import 'shell_cubit.dart';

/// The shell's tab builder: attendance and homework here, the rest as built so
/// far (home real, later tabs placeholders).
Widget familyTabBuilder(BuildContext context, ShellTab tab, KeyEntry entry) =>
    switch (tab) {
      ShellTab.attendance => attendanceTab(entry),
      ShellTab.homework => homeworkTab(entry),
      // Both modes: parents and students see exam results.
      ShellTab.exams => examsTab(entry),
      // Fail closed: money is built for a parent entry only.
      ShellTab.accounts when entry.scope == FamilyScope.parent => moneyTab(
        entry,
      ),
      _ => home.familyTabBuilder(context, tab, entry),
    };
