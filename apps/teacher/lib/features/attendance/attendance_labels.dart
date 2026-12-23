import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// The three marks a teacher can give, in display order.
const kMarkStatuses = [
  AttendanceStatus.present,
  AttendanceStatus.late,
  AttendanceStatus.absent,
];

String statusLabelAr(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => 'حاضر',
  AttendanceStatus.absent => 'غائب',
  AttendanceStatus.late => 'متأخر',
  AttendanceStatus.unknown => 'غير معروف',
};

MdPillTone statusTone(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => MdPillTone.ok,
  AttendanceStatus.late => MdPillTone.caution,
  AttendanceStatus.absent => MdPillTone.warn,
  _ => MdPillTone.neutral,
};

IconData statusIcon(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => Icons.check_rounded,
  AttendanceStatus.late => Icons.schedule_rounded,
  AttendanceStatus.absent => Icons.close_rounded,
  AttendanceStatus.unknown => Icons.remove_rounded,
};

/// The solid colour of a mark and what goes on it.
(Color, Color) statusFill(MdColors c, AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => (c.ok, c.surface),
  AttendanceStatus.late => (c.cautionFill, c.onCautionFill),
  AttendanceStatus.absent => (c.warnFill, c.onWarnFill),
  AttendanceStatus.unknown => (c.idle, c.text),
};

/// The colour of a mark as text on paper.
Color statusInk(MdColors c, AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => c.ok,
  AttendanceStatus.late => c.caution,
  AttendanceStatus.absent => c.warn,
  AttendanceStatus.unknown => c.text,
};
