import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/features/exam_paper/exam_paper_kit.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_camera.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_photo.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_reader.dart';

import 'fake_exams.dart';
import 'fake_groups.dart';
import 'fake_profile.dart';
import 'fake_results.dart';
import 'fake_students.dart';

const paperStudent3 = '00000000-0000-4000-8000-0000000000a3';

String paperQ(int i) =>
    '00000000-0000-4000-8000-0000000001${i.toString().padLeft(2, '0')}';

/// An exam on paper: [mcq] questions of 2 marks whose right option is the second, then [numeric] and [essays] ones.
ExamPaperKit paperKit({
  int mcq = 10,
  int numeric = 0,
  int essays = 0,
  bool shuffle = false,
  int? perStudent,
  String status = 'ready',
  List<(String, String)> students = const [
    (resStudent1, 'أحمد علي'),
    (resStudent2, 'منى سعيد'),
    (paperStudent3, 'يوسف كريم'),
  ],
  List<Map<String, dynamic>> Function(List<Map<String, dynamic>>)? change,
}) {
  final questions = [
    for (var i = 1; i <= mcq; i++) fileQuestion(paperQ(i), i),
    for (var i = mcq + 1; i <= mcq + numeric; i++)
      fileQuestion(paperQ(i), i, type: 'numeric'),
    for (var i = mcq + numeric + 1; i <= mcq + numeric + essays; i++)
      fileQuestion(paperQ(i), i, type: 'essay', marks: '5.00'),
  ];
  return ExamPaperKit(
    exam: ExamRow.fromJson({
      ...examJson(
        fakeExamId,
        status: status,
        kind: 'paper',
        qps: perStudent,
        questionCount: questions.length,
      ),
      'shuffleQuestions': shuffle,
      'shuffleOptions': shuffle,
    }),
    file: buildFile('questions', change?.call(questions) ?? questions),
    roster: [
      for (final (id, name) in students)
        StudentRow.fromJson(studentJson(id, name: name, groupId: fakeGroupId)),
    ],
    copy: TeacherCopy(TeacherProfileRow.fromJson(profileJson())),
    group: GroupRow.fromJson(groupJson(fakeGroupId)),
  );
}

/// A camera that sees what the test puts in front of it.
class FakeSheetCamera implements SheetCamera {
  final _shots = StreamController<SheetShot>.broadcast(sync: true);
  int lights = 0;
  bool disposed = false;

  void see(String code) => _shots.add((code: code, jpeg: Uint8List(1)));

  @override
  Stream<SheetShot> get shots => _shots.stream;

  @override
  Widget preview(BuildContext context) => const SizedBox(key: Key('camera'));

  @override
  Future<void> toggleLight() async => lights++;

  @override
  Future<void> dispose() async {
    disposed = true;
    await _shots.close();
  }
}

/// A sheet read without doubt: [picked] for each row, null for a blank one.
SheetScan cleanScan(List<int?> picked, {Set<int> doubt = const {}}) =>
    SheetScan(
      rows: [
        for (final (i, p) in picked.indexed)
          RowReading(
            doubt.contains(i)
                ? RowState.faint
                : p == null
                ? RowState.blank
                : RowState.clear,
            p,
            [for (var o = 0; o < 4; o++) o == p ? 0.7 : 0.02],
          ),
      ],
    );
