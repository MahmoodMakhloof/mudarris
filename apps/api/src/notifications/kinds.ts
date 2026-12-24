import { Permission } from '../permissions/permission.enum';

export const FAMILY_KINDS = [
  'attendance_present',
  'attendance_absent',
  'homework',
  'homework_set',
  'class_change',
  'payment_recorded',
  'invoice_extra',
  'fees_due',
  'exam_result',
  'daily_summary',
] as const;
/** Money, so the parent's alone: a student device never receives, lists or can mute them. */
export const PARENT_KINDS: readonly string[] = ['payment_recorded', 'invoice_extra', 'fees_due'];
export const STAFF_KINDS = ['pending_registration', 'plan_limit', 'billing', 'billing_notice'] as const;
export type NotificationKind = (typeof FAMILY_KINDS)[number] | (typeof STAFF_KINDS)[number];

export const STAFF_KIND_PERMISSION: Record<(typeof STAFF_KINDS)[number], Permission> = {
  pending_registration: Permission.ViewStudents,
  plan_limit: Permission.ManageSettings,
  billing: Permission.ManageSettings,
  billing_notice: Permission.ManageSettings,
};

/** Told to every family at one hour, about a day or a month: behind whatever is happening now (0055). */
export const CAN_WAIT: readonly NotificationKind[] = ['daily_summary', 'fees_due'];

export const CHANNEL: Record<NotificationKind, 'money' | 'school' | 'staff'> = {
  attendance_present: 'school',
  attendance_absent: 'school',
  homework: 'school',
  homework_set: 'school',
  class_change: 'school',
  payment_recorded: 'money',
  invoice_extra: 'money',
  fees_due: 'money',
  exam_result: 'school',
  daily_summary: 'school',
  pending_registration: 'staff',
  plan_limit: 'staff',
  billing: 'staff',
  billing_notice: 'staff',
};
