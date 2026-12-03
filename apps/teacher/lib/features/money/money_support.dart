import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/teacher_copy.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';

/// The teacher's title (for the receipt), once the profile has loaded. Null when
/// there is no profile layer or no profile row yet; the receipt is then not offered.
Future<TeacherCopy?> loadTeacherCopy(ProfileAccess? profile) async {
  if (profile == null) return null;
  try {
    final row = await profile.watch().firstWhere((r) => r != null);
    return TeacherCopy(row!);
  } on Object {
    return null;
  }
}

/// Student names and rows by id, from the live student list.
class StudentsById extends StatelessWidget {
  const StudentsById({
    super.key,
    required this.students,
    required this.builder,
  });

  final StudentsAccess students;
  final Widget Function(BuildContext context, Map<String, StudentEntry> byId)
  builder;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<StudentEntry>>(
    stream: students.watch(),
    builder: (context, snap) => builder(context, {
      for (final e in snap.data ?? const <StudentEntry>[]) e.student.id: e,
    }),
  );
}
