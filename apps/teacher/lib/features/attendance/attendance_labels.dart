import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// The three marks a teacher can give, in display order.
const kMarkStatuses = [
  AttendanceStatus.present,
  AttendanceStatus.absent,
  AttendanceStatus.late,
];

String statusLabelAr(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => 'حاضر',
  AttendanceStatus.absent => 'غائب',
  AttendanceStatus.late => 'متأخر',
  AttendanceStatus.unknown => 'غير معروف',
};

MdPillTone statusTone(AttendanceStatus s) => switch (s) {
  AttendanceStatus.present => MdPillTone.ok,
  AttendanceStatus.absent => MdPillTone.warn,
  _ => MdPillTone.neutral,
};
