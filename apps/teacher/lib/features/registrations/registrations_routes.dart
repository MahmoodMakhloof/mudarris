import '../../app/permission_gate.dart';

/// المزيد > طلبات التسجيل. The convert page is nested under it, so
/// `_moreRedirect` matches it by section prefix.
const kRegistrationsRoute = '/more/registrations';

String registrationConvertRoute(String id) =>
    '$kRegistrationsRoute/$id/convert';

final _convertRoute = RegExp(
  '^$kRegistrationsRoute/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/convert\$',
);

/// The extra permission a nested registrations page needs on top of the
/// section's `view_students`; null for an unknown page (the router then sends
/// the user to the section page, failing closed).
String? registrationsNestedPermission(String location) =>
    _convertRoute.hasMatch(location) ? kEditStudents : null;
