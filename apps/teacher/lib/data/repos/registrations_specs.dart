import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';
import 'students_specs.dart';

const _editStudents = 'edit_students';

/// Command specs of the registrations inbox (strict contracts in
/// `apps/api/src/registrations/registration.commands.ts`).
///
/// Both remove the waiting registration locally: the server hard-deletes it
/// (feed `delete`), and a rejection runs `resetAndPull`, which brings the row
/// back from the feed and re-projects only the commands still in the outbox.
final Map<String, CommandSpec> registrationSpecs = {
  'pending_registration.convert': const CommandSpec(
    type: 'pending_registration.convert',
    permission: _editStudents,
    labelAr: 'تحويل طلب تسجيل لطالب',
    applyLocal: _applyConvert,
  ),
  'pending_registration.dismiss': const CommandSpec(
    type: 'pending_registration.dismiss',
    permission: _editStudents,
    labelAr: 'رفض طلب تسجيل',
    applyLocal: _applyDismiss,
  ),
};

Future<void> _removeRegistration(Transaction tx, Object? id) => tx.delete(
  feedTableFor('pending_registrations')!.table,
  where: 'id = ?',
  whereArgs: [id],
);

Future<void> _applyDismiss(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => _removeRegistration(tx, payload['id']);

/// The registration leaves the list and the new student appears as a pending
/// row under the id the command carries (the id the server will use), so no
/// re-key is needed. [applyStudentCreate] is idempotent, rewrites
/// `pending_command_id` of a pending row and never touches an authoritative row.
Future<void> _applyConvert(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  await _removeRegistration(tx, payload['id']);
  await applyStudentCreate(
    tx,
    (payload['student']! as Map).cast<String, dynamic>(),
    commandId,
  );
}
