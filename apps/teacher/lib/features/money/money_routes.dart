/// المزيد > المتأخرات. The conflicts and adjustments pages are nested under it,
/// so `_moreRedirect` matches them by section prefix and holds each to its own
/// permission on top of the section's (`view_invoices`).
const kUnpaidRoute = '/more/unpaid';
const kConflictsRoute = '/more/unpaid/conflicts';
const kAdjustmentsRoute = '/more/unpaid/adjustments';

/// الحسابات > مبلغ على مجموعة (`edit_invoices`); [groupId] is the one it opens on.
const kGroupExtraRoute = '/accounts/extra';
String groupExtraRoute([String? groupId]) =>
    groupId == null ? kGroupExtraRoute : '$kGroupExtraRoute?group=$groupId';

/// The month report lives under its own More section (`view_reports`).
const kReportsRoute = '/more/reports';

/// المزيد > الإعدادات > تقويم الحساب (`manage_settings`).
const kCalendarRoute = '/more/settings/calendar';

/// Nested /more routes of money: route -> the extra permission.
const Map<String, String> kMoneyNestedRoutes = {
  kConflictsRoute: 'view_payments',
  kAdjustmentsRoute: 'view_invoices',
};
