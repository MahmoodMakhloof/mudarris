import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/registrations_repository.dart';
import '../../data/repos/students_repository.dart';
import '../students/student_form_page.dart';
import '../subscription/upgrade_sheet.dart';

/// Converts a registration: the student form, prefilled from the registration
/// (name, phones, exemption reason). The teacher picks the group; saving queues
/// one `pending_registration.convert`, never a separate `student.create`.
///
/// The registration is read once: converting removes it from the live list, and
/// the page must not flip to "missing" while it closes.
class ConvertRegistrationPage extends StatefulWidget {
  const ConvertRegistrationPage({
    super.key,
    required this.registrations,
    required this.students,
    required this.registrationId,
    this.groups,
    this.profile,
    this.planPreflight,
  });

  final RegistrationsAccess registrations;
  final StudentsAccess students;
  final GroupsAccess? groups;
  final ProfileAccess? profile;
  final String registrationId;
  final Future<PlanLimitInfo?> Function()? planPreflight;

  @override
  State<ConvertRegistrationPage> createState() =>
      _ConvertRegistrationPageState();
}

class _ConvertRegistrationPageState extends State<ConvertRegistrationPage> {
  late final Future<PendingRegistrationRow?> _row = _find();

  Future<PendingRegistrationRow?> _find() async {
    try {
      for (final r in await widget.registrations.watch().first) {
        if (r.id == widget.registrationId) return r;
      }
    } on Object {
      // Treated like a missing registration.
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PendingRegistrationRow?>(
    future: _row,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return const Scaffold(
          appBar: MdAppBar(title: 'تحويل لطالب', section: MdSection.people),
          body: Center(child: CircularProgressIndicator()),
        );
      }
      final r = snap.data;
      if (r == null) {
        return const Scaffold(
          appBar: MdAppBar(title: 'تحويل لطالب', section: MdSection.people),
          body: Center(
            child: MdEmptyState(
              key: Key('registrationMissing'),
              title: 'الطلب مش موجود',
              body: 'ممكن يكون اتحول أو اترفض قبل كده.',
            ),
          ),
        );
      }
      return StudentFormPage(
        students: widget.students,
        groups: widget.groups,
        profile: widget.profile,
        title: 'تحويل لطالب',
        planPreflight: widget.planPreflight,
        prefill: draftFromRegistration(r),
        onCreate: (draft) async {
          await widget.registrations.convert(r.id, draft);
        },
      );
    },
  );
}
