import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../repos/attendance_specs.dart';
import '../repos/classes_specs.dart';
import '../repos/exam_results_specs.dart';
import '../repos/exams_specs.dart';
import '../repos/expenses_specs.dart';
import '../repos/groups_specs.dart';
import '../repos/homework_specs.dart';
import '../repos/money_specs.dart';
import '../repos/profile_specs.dart';
import '../repos/question_bank_specs.dart';
import '../repos/registrations_specs.dart';
import '../repos/students_specs.dart';

/// Applies a command's effect to the local tables inside the enqueue transaction.
/// Must be idempotent (a re-projection after a reset runs it again).
typedef ApplyLocal =
    Future<void> Function(
      Transaction tx,
      Map<String, dynamic> payload,
      String commandId,
    );

/// Runs inside the transaction that handles an `applied` result (ledger P3-9),
/// e.g. `lesson.create` re-keying on `data.canonicalId`.
typedef OnResult =
    Future<void> Function(
      Transaction tx,
      Map<String, dynamic> payload,
      CommandResult result,
    );

/// One command type the app sends. Every feature task registers its own entry in
/// [kCommandSpecs] (with its Arabic label, ledger P3-9).
class CommandSpec {
  const CommandSpec({
    required this.type,
    required this.labelAr,
    required this.applyLocal,
    this.permission,
    this.onResult,
  });

  final String type;

  /// Permission the server checks, when the command has one.
  final String? permission;

  /// Arabic name shown on the sync status page and in rejection lists.
  final String labelAr;
  final ApplyLocal applyLocal;
  final OnResult? onResult;
}

/// Every command type the app sends. Feature tasks add entries here.
final Map<String, CommandSpec> kCommandSpecs = {
  ...profileSpecs,
  ...groupSpecs,
  ...studentSpecs,
  ...attendanceSpecs,
  ...homeworkSpecs,
  ...classSpecs,
  ...moneySpecs,
  ...expenseSpecs,
  ...registrationSpecs,
  ...questionBankSpecs,
  ...examSpecs,
  ...examResultSpecs,
};

/// The Arabic label of [type]; `إجراء (<type>)` when it is not registered.
String commandLabelAr(String type, {Map<String, CommandSpec>? specs}) =>
    (specs ?? kCommandSpecs)[type]?.labelAr ?? 'إجراء ($type)';
