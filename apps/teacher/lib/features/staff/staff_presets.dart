/// The 24 permissions, in the order of `apps/api/src/permissions/permission.enum.ts`.
/// `test/features/staff/role_presets_drift_test.dart` compares this file with a fixture
/// generated from the API sources (ruling P3-26f), so a server change fails a test.
const List<String> kAllPermissions = [
  'view_students',
  'edit_students',
  'delete_students',
  'view_groups',
  'edit_groups',
  'view_invoices',
  'edit_invoices',
  'collect_payments',
  'view_payments',
  'view_exams',
  'create_exams',
  'run_exams',
  'view_results',
  'grade_exams',
  'mark_attendance',
  'view_attendance',
  'mark_homework',
  'view_homework',
  'send_whatsapp',
  'view_reports',
  'manage_employees',
  'manage_settings',
  'manage_backup',
  'manage_access_codes',
];

/// The roles an owner can hand out (`STAFF_ROLES`).
const List<String> kStaffRoles = ['supervisor', 'cashier', 'assistant'];

/// Default permissions per role (`ROLE_PRESETS` in `role-presets.ts`).
const Map<String, List<String>> kRolePresets = {
  'supervisor': kAllPermissions,
  'cashier': [
    'view_students',
    'view_groups',
    'view_invoices',
    'view_payments',
    'edit_invoices',
    'collect_payments',
    'mark_attendance',
    'view_attendance',
    'mark_homework',
    'view_homework',
    'send_whatsapp',
  ],
  'assistant': [
    'view_students',
    'view_groups',
    'view_invoices',
    'view_payments',
    'view_exams',
    'view_results',
    'mark_attendance',
    'view_attendance',
    'mark_homework',
    'view_homework',
    'send_whatsapp',
  ],
};

/// The Arabic label of a role key (the owner is never chosen, only shown).
String roleLabelAr(String role) => switch (role) {
  'owner' => 'المالك',
  'supervisor' => 'مشرف',
  'cashier' => 'كاشير',
  'assistant' => 'مساعد',
  _ => role,
};

/// What a role is for, in one line, so nobody has to read the twenty-four permissions to choose.
String roleNoteAr(String role) => switch (role) {
  'supervisor' => 'كل حاجة زيك، والإعدادات كمان',
  'cashier' => 'التحصيل والحضور والواجب، ويبعت للأهالي',
  'assistant' =>
    'الحضور والواجب، ويبعت للأهالي، ويشوف الفواتير والنتايج من غير ما يغيّرها',
  _ => '',
};

/// One Arabic label per permission.
const Map<String, String> kPermissionLabelsAr = {
  'view_students': 'عرض الطلاب',
  'edit_students': 'إضافة وتعديل الطلاب',
  'delete_students': 'حذف الطلاب',
  'view_groups': 'عرض المجموعات',
  'edit_groups': 'إضافة وتعديل المجموعات',
  'view_invoices': 'عرض الفواتير',
  'edit_invoices': 'إنشاء وتعديل الفواتير',
  'collect_payments': 'تحصيل المدفوعات',
  'view_payments': 'عرض المدفوعات',
  'view_exams': 'عرض الامتحانات',
  'create_exams': 'إنشاء الامتحانات',
  'run_exams': 'تشغيل الامتحانات',
  'view_results': 'عرض النتايج',
  'grade_exams': 'تصحيح الامتحانات',
  'mark_attendance': 'تسجيل الحضور',
  'view_attendance': 'عرض الحضور',
  'mark_homework': 'تسجيل الواجبات',
  'view_homework': 'عرض الواجبات',
  'send_whatsapp': 'إرسال رسائل واتساب',
  'view_reports': 'عرض التقارير',
  'manage_employees': 'إدارة المساعدين',
  'manage_settings': 'إدارة الإعدادات',
  'manage_backup': 'تنزيل نسخة من البيانات',
  'manage_access_codes': 'إدارة أكواد العائلة',
};

/// A titled block of ticks.
class PermissionGroup {
  const PermissionGroup(this.title, this.permissions);

  final String title;
  final List<String> permissions;
}

/// The display groups of the tick list; every permission is in exactly one.
const List<PermissionGroup> kPermissionGroups = [
  PermissionGroup('الطلاب', [
    'view_students',
    'edit_students',
    'delete_students',
  ]),
  PermissionGroup('المجموعات', ['view_groups', 'edit_groups']),
  PermissionGroup('الفواتير والمدفوعات', [
    'view_invoices',
    'edit_invoices',
    'collect_payments',
    'view_payments',
  ]),
  PermissionGroup('الامتحانات', [
    'view_exams',
    'create_exams',
    'run_exams',
    'view_results',
    'grade_exams',
  ]),
  PermissionGroup('الحضور والواجبات', [
    'view_attendance',
    'mark_attendance',
    'view_homework',
    'mark_homework',
  ]),
  PermissionGroup('التواصل', [
    'send_whatsapp',
    'view_reports',
    'manage_access_codes',
  ]),
  PermissionGroup('الإدارة', [
    'manage_employees',
    'manage_settings',
    'manage_backup',
  ]),
];
