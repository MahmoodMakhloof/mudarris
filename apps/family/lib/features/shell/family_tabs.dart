import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/keyring_store.dart';
import '../attendance/attendance_tab.dart';
import '../exams/exams_page.dart';
import '../home/home_tab.dart' as home;
import '../homework/homework_tab.dart';
import '../lan_exam/exam_now_tab.dart';
import '../money/money_page.dart';
import 'shell_cubit.dart';

/// The shell's tab builder. Exhaustive over [ShellTab]: a tab added without a
/// screen does not compile (there is no "coming soon" fallback).
Widget familyTabBuilder(BuildContext context, ShellTab tab, KeyEntry entry) =>
    switch (tab) {
      ShellTab.attendance => attendanceTab(entry),
      ShellTab.homework => homeworkTab(entry),
      // Both modes: parents and students see exam results.
      ShellTab.exams => examsTab(entry),
      // Fail closed: money is built for a parent entry only.
      ShellTab.accounts =>
        entry.scope == FamilyScope.parent
            ? moneyTab(entry)
            : const SizedBox.shrink(),
      // The student's live-exam entry; nothing for any other mode.
      ShellTab.examNow => examNowTab(entry),
      ShellTab.home => home.homeTab(entry),
    };
