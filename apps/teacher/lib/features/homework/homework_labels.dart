import 'package:flutter/widgets.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// The four marks a teacher can give, in display order.
const kHomeworkStatuses = [
  HomeworkStatus.notSubmitted,
  HomeworkStatus.done,
  HomeworkStatus.notDone,
  HomeworkStatus.late,
];

String homeworkLabelAr(HomeworkStatus s) => switch (s) {
  HomeworkStatus.notSubmitted => 'لم يُسلَّم',
  HomeworkStatus.done => 'تم',
  HomeworkStatus.notDone => 'لم يتم',
  HomeworkStatus.late => 'متأخر',
  HomeworkStatus.unknown => 'غير معروف',
};

MdPillTone homeworkTone(HomeworkStatus s) => switch (s) {
  HomeworkStatus.done => MdPillTone.ok,
  HomeworkStatus.notDone || HomeworkStatus.notSubmitted => MdPillTone.warn,
  HomeworkStatus.late => MdPillTone.caution,
  HomeworkStatus.unknown => MdPillTone.neutral,
};

/// The solid colour of a mark and what goes on it.
(Color, Color) homeworkFill(MdColors c, HomeworkStatus s) => switch (s) {
  HomeworkStatus.done => (c.ok, c.surface),
  HomeworkStatus.late => (c.cautionFill, c.onCautionFill),
  HomeworkStatus.notDone ||
  HomeworkStatus.notSubmitted => (c.warnFill, c.onWarnFill),
  HomeworkStatus.unknown => (c.idle, c.text),
};

/// The colour of a mark as text on paper.
Color homeworkInk(MdColors c, HomeworkStatus s) => switch (s) {
  HomeworkStatus.done => c.ok,
  HomeworkStatus.late => c.caution,
  HomeworkStatus.notDone || HomeworkStatus.notSubmitted => c.warn,
  HomeworkStatus.unknown => c.text,
};
