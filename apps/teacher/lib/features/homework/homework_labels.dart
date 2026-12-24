import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// The four marks a teacher can give, in display order: the same as for attendance, with the notebook left at home before
/// the homework not done.
const kHomeworkStatuses = [
  HomeworkStatus.done,
  HomeworkStatus.late,
  HomeworkStatus.notSubmitted,
  HomeworkStatus.notDone,
];

String homeworkLabelAr(HomeworkStatus s) => switch (s) {
  HomeworkStatus.notSubmitted => 'ماتسلّمش',
  HomeworkStatus.done => 'تم',
  HomeworkStatus.notDone => 'ماتعملش',
  HomeworkStatus.late => 'متأخر',
  HomeworkStatus.unknown => 'مش معروف',
};

MdPillTone homeworkTone(HomeworkStatus s) => switch (s) {
  HomeworkStatus.done => MdPillTone.ok,
  HomeworkStatus.notDone || HomeworkStatus.notSubmitted => MdPillTone.warn,
  HomeworkStatus.late => MdPillTone.caution,
  HomeworkStatus.unknown => MdPillTone.neutral,
};

IconData homeworkIcon(HomeworkStatus s) => switch (s) {
  HomeworkStatus.done => Icons.check_rounded,
  HomeworkStatus.late => Icons.schedule_rounded,
  HomeworkStatus.notSubmitted => Icons.no_backpack_outlined,
  HomeworkStatus.notDone => Icons.close_rounded,
  HomeworkStatus.unknown => Icons.remove_rounded,
};

/// The solid colour of a mark and what goes on it.
(Color, Color) homeworkFill(MdColors c, HomeworkStatus s) => switch (s) {
  HomeworkStatus.done => (c.ok, c.surface),
  HomeworkStatus.late => (c.cautionFill, c.onCautionFill),
  HomeworkStatus.notSubmitted => (c.surfaceInverse, c.onSurfaceInverse),
  HomeworkStatus.notDone => (c.warnFill, c.onWarnFill),
  HomeworkStatus.unknown => (c.idle, c.text),
};

/// The colour of a mark as text on paper.
Color homeworkInk(MdColors c, HomeworkStatus s) => switch (s) {
  HomeworkStatus.done => c.ok,
  HomeworkStatus.late => c.caution,
  HomeworkStatus.notDone => c.warn,
  HomeworkStatus.notSubmitted || HomeworkStatus.unknown => c.text,
};
