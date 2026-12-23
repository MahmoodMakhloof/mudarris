import 'package:mudarris_design/mudarris_design.dart';

/// The [MdPill] tone for an invoice status wire value.
///
/// `overdue` is not a server status; screens derive it (unpaid past the due
/// date) and pass the string here. Unknown values are neutral.
MdPillTone invoiceTone(String status) => switch (status) {
  'paid' => MdPillTone.ok,
  'partial' => MdPillTone.caution,
  'pending' => MdPillTone.neutral,
  'overdue' => MdPillTone.warn,
  'cancelled' => MdPillTone.neutral,
  _ => MdPillTone.neutral,
};

/// The [MdPill] tone for an attendance status wire value. Unknown values are
/// neutral.
MdPillTone attendanceTone(String status) => switch (status) {
  'present' => MdPillTone.ok,
  'late' => MdPillTone.caution,
  'absent' => MdPillTone.warn,
  _ => MdPillTone.neutral,
};
