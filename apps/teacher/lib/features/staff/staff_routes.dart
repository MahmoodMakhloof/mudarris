/// المزيد > المساعدين. The form is nested under it, so `_moreRedirect` matches it by
/// section prefix (both nested pages need the section's `manage_employees`).
const kStaffRoute = '/more/employees';
const kStaffNewRoute = '/more/employees/new';
const kStaffPermission = 'manage_employees';

String staffEditRoute(String id) => '$kStaffRoute/$id';

final _editRoute = RegExp(
  '^$kStaffRoute/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\$',
);

/// The permission a nested staff page needs; null for an unknown page (the router
/// then sends the user to the section page, failing closed).
String? staffNestedPermission(String location) =>
    location == kStaffNewRoute || _editRoute.hasMatch(location)
    ? kStaffPermission
    : null;
