/// المزيد > الحضور. The scan page is nested under it, so `_moreRedirect` matches
/// it by section prefix (and holds it to [kScanPermission] on top).
const kAttendanceRoute = '/more/attendance';
const kAttendanceScanRoute = '/more/attendance/scan';

/// The roll call of one group.
String attendanceRouteFor(String groupId) => '$kAttendanceRoute?group=$groupId';

const kScanPermission = 'mark_attendance';

/// Nested /more routes other than settings: route -> extra permission.
const Map<String, String> kMoreNestedRoutes = {
  kAttendanceScanRoute: kScanPermission,
};
