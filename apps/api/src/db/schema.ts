import type { ColumnType, Generated } from 'kysely';
import type { AccessScope } from '../common/access-scope';
import type { AnswerOut } from '../exams/grading';

// timestamptz columns: pg returns Date; inserts/updates accept Date or an ISO string.
/** NOT NULL with a DB default (optional on insert). */
type Timestamp = ColumnType<Date, Date | string | undefined, Date | string>;
/** NOT NULL without a default (required on insert). */
type RequiredTimestamp = ColumnType<Date, Date | string, Date | string>;
/** Nullable (optional on insert, defaults to NULL). */
type NullableTimestamp = ColumnType<Date | null, Date | string | null | undefined, Date | string | null>;
type Uuid = string;

export interface TenantsTable {
  id: Uuid;
  slug: string | null;
  display_name: string;
  status: Generated<'trial' | 'active' | 'past_due' | 'suspended' | 'cancelled'>;
  created_at: Timestamp;
  referral_code: string | null;
  referred_by_tenant_id: string | null;
  referral_source: 'teacher' | 'family' | 'page' | null;
  signup_ref: string | null;
}

/** Global (no RLS): old slugs held for SLUG_HOLD_DAYS after a rename (0033). */
export interface TenantSlugHistoryTable {
  old_slug: string;
  owner_tenant_id: Uuid;
  changed_at: Timestamp;
}

/** Global (no RLS): platform admins, above every tenant (0035). Created by the create-admin CLI. */
export interface PlatformAdminsTable {
  id: Uuid;
  email: string;
  password_hash: string;
  /** AES-256-GCM iv(12)|tag(16)|ct under HKDF(CODE_ENC_KEY, 'mudarris-admin-totp'). */
  totp_secret_enc: Buffer;
  /** Last TOTP step that logged in (bigint: pg returns a string). */
  totp_last_step: ColumnType<string, string | number | undefined, string | number>;
  status: Generated<'active' | 'disabled'>;
  created_at: Timestamp;
}

/** Global (no RLS): one row per admin login; only sha256 of the refresh token (0035). */
export interface PlatformAdminSessionsTable {
  id: Uuid;
  admin_id: Uuid;
  token_hash: Buffer;
  /** The hash rotated out by the last refresh; presenting it again = reuse (0037). */
  prev_token_hash: Buffer | null;
  created_at: Timestamp;
  absolute_expires_at: RequiredTimestamp;
  revoked_at: NullableTimestamp;
}

export interface StaffUsersTable {
  id: Uuid;
  email: string;
  password_hash: string;
  display_name: string;
  must_change_password: Generated<boolean>;
  /** His own number, for whoever runs the platform (0053); never on his page. */
  phone: string | null;
  created_at: Timestamp;
}

export interface MembershipsTable {
  id: Uuid;
  tenant_id: Uuid;
  user_id: Uuid;
  role: 'owner' | 'supervisor' | 'cashier' | 'assistant';
  permissions: Generated<string[]>;
  status: Generated<'active' | 'disabled'>;
  /** Staff alerts bell: alerts created after this are unread. */
  alerts_seen_at: NullableTimestamp;
}

export interface RefreshTokensTable {
  id: Uuid;
  user_id: Uuid;
  family_id: Uuid;
  token_hash: Buffer;
  expires_at: RequiredTimestamp;
  rotated_at: NullableTimestamp;
  revoked_at: NullableTimestamp;
  device_name: string | null;
}

/** Global (no tenant): staff password-reset tokens, stored only as sha256. Phase 2d. */
export interface PasswordResetTokensTable {
  id: Uuid;
  user_id: Uuid;
  token_hash: Buffer;
  created_at: Timestamp;
  expires_at: RequiredTimestamp;
  used_at: NullableTimestamp;
}

export interface StudentsTable {
  id: Uuid;
  tenant_id: Uuid;
  name: string;
  card_code: string;
  phone: string | null;
  parent_name: string | null;
  parent_phone: string | null;
  group_id: string | null;
  discount_type: Generated<'none' | 'sibling' | 'free' | 'custom'>;
  discount_value: ColumnType<string, string | undefined, string>;
  discount_is_percent: Generated<boolean>;
  exemption_reason: string | null;
  family_id: string | null;
  is_private: Generated<boolean>;
  custom_monthly_fee: string | null;
  private_schedule: unknown | null;
  status: Generated<'active' | 'inactive' | 'suspended'>;
  notes: string | null;
  /** `date`; selected as YYYY-MM-DD text (see student.view.ts). */
  join_date: string | null;
  deleted_at: NullableTimestamp;
  /** Set when an offline create pushed the tenant past its plan limit (Phase 6). */
  over_limit_at: NullableTimestamp;
  created_at: Timestamp;
  /** Server time; stamped by the sync_touch_updated_at trigger. */
  updated_at: Timestamp;
}

export interface TeacherProfilesTable {
  tenant_id: Uuid;
  display_name: string;
  honorific: Generated<'mister' | 'ustaz' | 'miss' | 'ustaza'>;
  gender: Generated<'male' | 'female'>;
  subjects: Generated<string[]>;
  grades_taught: Generated<string[]>;
  timezone: Generated<string>;
  currency: Generated<'EGP'>;
  contact_phone: string | null;
  /** Where parents transfer the fees: a phone wallet, and an InstaPay address, mobile or link. Written by the owner only. */
  pay_wallet: string | null;
  pay_instapay: string | null;
  slogan: string | null;
  bio: string | null;
  registration_open: Generated<boolean>;
  billing_mode: Generated<'monthly' | 'per_session'>;
  bill_day: Generated<number>;
  half_month_threshold: Generated<number>;
  grace_days: Generated<number>;
  /** numeric(5,2): pg returns a string such as "50.00". */
  sibling_discount_percent: ColumnType<string, number | string | undefined, number | string>;
  /** jsonb: write JSON.stringify(...). */
  exemption_reasons: ColumnType<{ key: string; label: string }[], string | undefined, string>;
  /** Phase 2d: daily family summary at this tenant-local hour (0-23). */
  daily_summary_enabled: Generated<boolean>;
  daily_summary_hour: Generated<number>;
  /** Phase 2d: push quiet hours, tenant-local 0-23; both null or both set, start <> end; may wrap midnight. */
  quiet_hours_start: number | null;
  quiet_hours_end: number | null;
  /** Parents are reminded of unpaid fees by themselves. */
  fee_reminders: Generated<boolean>;
  /** Phase 5: teacher page accent (one of ACCENTS) and whether the public page shows group times. */
  accent: Generated<'green' | 'blue' | 'cyan' | 'violet' | 'pink' | 'orange' | 'brown' | 'navy' | 'slate'>;
  page_show_schedule: Generated<boolean>;
  /** Phase 5: logo/cover objects (TenantStorage.brandKey); sha256 hex and sniffed type, both set or both null. */
  logo_sha256: string | null;
  logo_type: 'image/png' | 'image/jpeg' | 'image/webp' | null;
  cover_sha256: string | null;
  cover_type: 'image/png' | 'image/jpeg' | 'image/webp' | null;
  /** Server time; stamped by the sync_touch_updated_at trigger. */
  updated_at: Timestamp;
}

export interface TeacherLinksTable {
  id: Uuid;
  tenant_id: Uuid;
  platform: 'website' | 'youtube' | 'facebook' | 'tiktok' | 'instagram' | 'telegram' | 'x' | 'whatsapp';
  url: string;
  sort_order: Generated<number>;
  updated_at: Timestamp;
}

export interface GroupsTable {
  id: Uuid;
  tenant_id: Uuid;
  name: string;
  subject: string;
  stage: 'primary' | 'preparatory' | 'secondary';
  grade_year: string;
  /** jsonb: write JSON.stringify(...). */
  schedule: Generated<unknown[]>;
  /** The teacher's limit; null: none (0052). */
  max_students: number | null;
  billing_mode: Generated<'monthly' | 'per_session'>;
  price_per_month: ColumnType<string, string | undefined, string>;
  price_per_session: ColumnType<string, string | undefined, string>;
  /** By the class: how many the teacher collects at once. It bills nothing by itself. */
  sessions_per_payment: Generated<number>;
  /** By the class: a class the student missed is billed like one he came to. */
  charge_absence: Generated<boolean>;
  is_online: Generated<boolean>;
  color: string | null;
  sort_order: Generated<number>;
  status: Generated<'active' | 'archived' | 'deleted'>;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface LessonsTable {
  id: Uuid;
  tenant_id: Uuid;
  subject: string;
  stage: 'primary' | 'preparatory' | 'secondary';
  grade_year: string | null;
  term: 'term1' | 'term2' | null;
  name: string;
  sort_order: Generated<number>;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface QuestionBankTable {
  id: Uuid;
  tenant_id: Uuid;
  subject: string;
  stage: 'primary' | 'preparatory' | 'secondary';
  grade_year: string | null;
  term: 'term1' | 'term2' | null;
  lesson_id: Uuid | null;
  type: 'mcq' | 'numeric' | 'essay';
  text: string | null;
  text_ar: string | null;
  image_id: Uuid | null;
  option_count: number | null;
  /** jsonb: write JSON.stringify(...). */
  options: ColumnType<string[] | null, string | null | undefined, string | null>;
  /** jsonb: write JSON.stringify(...). */
  options_ar: ColumnType<string[] | null, string | null | undefined, string | null>;
  options_in_image: Generated<boolean>;
  /** jsonb: write JSON.stringify(...). */
  correct_options: ColumnType<number[] | null, string | null | undefined, string | null>;
  /** jsonb: write JSON.stringify(...). */
  accepted_answers: ColumnType<string[] | null, string | null | undefined, string | null>;
  explanation: string | null;
  explanation_image_id: Uuid | null;
  difficulty: 'easy' | 'medium' | 'hard' | null;
  /** jsonb: write JSON.stringify(...). */
  tags: ColumnType<string[], string | undefined, string>;
  /** numeric(7,2) as a decimal string. */
  default_marks: ColumnType<string, string | undefined, string>;
  times_used: Generated<number>;
  deleted_at: NullableTimestamp;
  created_at: Timestamp;
  updated_at: Timestamp;
}

/** jsonb column: reads as T, writes JSON.stringify(...). */
type JsonCol<T> = ColumnType<T, string | undefined, string>;

export type ExamStatus = 'draft' | 'ready' | 'running' | 'paused' | 'finished' | 'deleted';

export interface ExamsTable {
  id: Uuid;
  tenant_id: Uuid;
  group_id: Uuid;
  kind: 'online' | 'paper';
  title: string;
  subject: string;
  term: 'term1' | 'term2' | null;
  /** `date`; selected as YYYY-MM-DD text (see exam.view.ts); written as YYYY-MM-DD. */
  exam_date: ColumnType<string, string, string>;
  duration_minutes: number;
  shuffle_questions: Generated<boolean>;
  shuffle_options: Generated<boolean>;
  allow_back: Generated<boolean>;
  questions_per_student: number | null;
  essays_per_student: number | null;
  participant_student_ids: JsonCol<string[]>;
  smart_students: JsonCol<{ studentId: string; hardCount: number | null }[]>;
  bonus_student_ids: JsonCol<string[]>;
  show_wrong_answers_student_ids: JsonCol<string[]>;
  essay_graders: JsonCol<{ staffId: string; questionIds: string[] }[]>;
  status: Generated<ExamStatus>;
  questions_hash: string | null;
  essays_hash: string | null;
  question_count: Generated<number>;
  essay_count: Generated<number>;
  bonus_count: Generated<number>;
  /** numeric(7,2) as a decimal string. */
  marks_pool: ColumnType<string, string | undefined, string>;
  /** What a paper exam without questions is marked out of (numeric(7,2)); null for every other exam. */
  paper_total: ColumnType<string | null, string | null | undefined, string | null>;
  created_at: Timestamp;
  updated_at: Timestamp;
}

/** The question fields an exam snapshot keeps besides type, marks and the answer key. */
export interface ExamQuestionContent {
  text: string | null;
  textAr: string | null;
  imageId: string | null;
  optionCount: number | null;
  options: string[] | null;
  optionsAr: string[] | null;
  optionsInImage: boolean;
  explanation: string | null;
  explanationImageId: string | null;
}

/** NOT synced: question snapshots with answer keys (served only as signed files). */
export interface ExamQuestionsTable {
  id: Uuid;
  tenant_id: Uuid;
  exam_id: Uuid;
  bank_question_id: Uuid | null;
  position: number;
  type: 'mcq' | 'numeric' | 'essay';
  is_bonus: Generated<boolean>;
  /** numeric(7,2) as a decimal string. */
  marks: string;
  difficulty: 'easy' | 'medium' | 'hard' | null;
  content: ColumnType<ExamQuestionContent, string, string>;
  correct_options: ColumnType<number[] | null, string | null | undefined, string | null>;
  accepted_answers: ColumnType<string[] | null, string | null | undefined, string | null>;
  cancelled: Generated<boolean>;
}

type ResultStatus = 'in_progress' | 'submitted' | 'timed_out' | 'blocked';
/** numeric(7,2) marks as a decimal string (DB default 0 on insert). */
type MarksCol = ColumnType<string, string | undefined, string>;

/** Synced: one per (exam, student); a cache re-derived by ExamResults.recompute. */
export interface ExamResultsTable {
  id: Uuid;
  tenant_id: Uuid;
  exam_id: Uuid;
  student_id: Uuid;
  source: ColumnType<'online' | 'paper' | null, 'online' | 'paper' | null | undefined, 'online' | 'paper' | null>;
  attempt: ColumnType<number | null, number | null | undefined, number | null>;
  revision: ColumnType<number | null, number | null | undefined, number | null>;
  status: ColumnType<ResultStatus | null, ResultStatus | null | undefined, ResultStatus | null>;
  winning_submission_id: ColumnType<Uuid | null, Uuid | null | undefined, Uuid | null>;
  answers: JsonCol<AnswerOut[]>;
  unknown_answer_ids: JsonCol<string[]>;
  started_at: NullableTimestamp;
  submitted_at: NullableTimestamp;
  time_taken_seconds: ColumnType<number | null, number | null | undefined, number | null>;
  blocked_reason: ColumnType<string | null, string | null | undefined, string | null>;
  tab_switches: JsonCol<{ ts: string; event: 'hidden' | 'visible' }[]>;
  tab_switch_count: Generated<number>;
  /** The printed model a paper was entered for, from 1; null for an online result or a paper of the student's own order. */
  paper_model: ColumnType<number | null, number | null | undefined, number | null>;
  off_roster: Generated<boolean>;
  total_marks: MarksCol;
  auto_score: MarksCol;
  essay_score: MarksCol;
  score: MarksCol;
  bonus_earned: MarksCol;
  manual_bonus: MarksCol;
  bonus: MarksCol;
  effective_score: MarksCol;
  /** numeric(5,2). */
  percentage: MarksCol;
  rank: ColumnType<number | null, number | null | undefined, number | null>;
  essay_state: Generated<'none' | 'pending' | 'approved'>;
  essays_total: Generated<number>;
  essays_graded: Generated<number>;
  approved_submission_id: ColumnType<Uuid | null, Uuid | null | undefined, Uuid | null>;
  approved_by: ColumnType<Uuid | null, Uuid | null | undefined, Uuid | null>;
  approved_at: NullableTimestamp;
  family_visible: Generated<boolean>;
  family_visible_at: NullableTimestamp;
  created_at: Timestamp;
  updated_at: Timestamp;
}

/** NOT synced, append-only (SELECT, INSERT): every distinct submission payload of a result. */
export interface ExamResultSubmissionsTable {
  /** The commandId that stored it. */
  id: Uuid;
  tenant_id: Uuid;
  result_id: Uuid;
  source: 'online' | 'paper';
  attempt: number;
  revision: number;
  status: ResultStatus;
  payload: ColumnType<Record<string, unknown>, string, never>;
  payload_hash: string;
  client_ts: RequiredTimestamp;
  received_at: Timestamp;
  actor_id: Uuid;
  /** The exam's status when the submission was stored (R12). */
  exam_status_at_receipt: ExamStatus;
}

/** NOT synced, append-only (SELECT, INSERT): essay grades; the latest (effective_ts, id) per question wins. */
export interface EssayGradeEventsTable {
  /** The commandId that stored it. */
  id: Uuid;
  tenant_id: Uuid;
  result_id: Uuid;
  question_id: Uuid;
  /** numeric(7,2) as a decimal string. */
  marks: string;
  feedback: string | null;
  client_ts: RequiredTimestamp;
  effective_ts: RequiredTimestamp;
  received_at: Timestamp;
  actor_id: Uuid;
}

export interface LessonAliasesTable {
  tenant_id: Uuid;
  alias_id: Uuid;
  lesson_id: Uuid;
  created_at: Timestamp;
}

export interface PendingRegistrationsTable {
  id: Uuid;
  tenant_id: Uuid;
  name: string;
  name_norm: string;
  grade_year: string;
  phone: string | null;
  parent_phone: string;
  area_name: string;
  exemption_reason: string | null;
  /** The guardian who agreed on the form, and to which text (0043); null while guardians are not asked. */
  guardian_name: string | null;
  consent_version: number | null;
  /** The group asked for (0052); null: any. */
  group_id: Uuid | null;
  /** Server time. */
  submitted_at: Timestamp;
  updated_at: Timestamp;
}

/** Who was erased and which teacher waits to be (0044): ids only. */
export interface ErasuresTable {
  id: Generated<Uuid>;
  /** Not tenant_id: the list is the platform's own (0044). */
  owner_tenant_id: Uuid;
  /** Null: the teacher's whole account. */
  student_id: Uuid | null;
  requested_at: Timestamp;
  /** Null: a teacher who asked and is still here. */
  erased_at: NullableTimestamp;
  files_erased_at: NullableTimestamp;
}

/** The guardian's consent (0043). Rows are only added: the latest one of a student is where he stands. */
export interface GuardianConsentsTable {
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  decision: 'given' | 'withdrawn';
  source: 'registration' | 'link' | 'family_app' | 'paper';
  text_version: number;
  guardian_name: string | null;
  /** The staff member who holds the signed paper; null for the other ways. */
  recorded_by: Uuid | null;
  decided_at: Timestamp;
  created_at: Timestamp;
}

/** What guardians agree to, in versions that are never edited (0043). */
export interface ConsentTextsTable {
  version: number;
  body: string;
  created_at: Timestamp;
}

/** One row (0043): whether guardians are asked, what they read, and the oldest text whose consent still counts. */
export interface ConsentSettingsTable {
  id: Generated<boolean>;
  asked: Generated<boolean>;
  version: number;
  accepted_from: number;
  updated_at: Timestamp;
}

/** One row (0045): how to reach the people who run the platform. */
export interface ContactSettingsTable {
  id: Generated<boolean>;
  /** Country code, then the number, digits only (as wa.me takes it); null when there is only the mail. */
  whatsapp: string | null;
  email: string;
  updated_at: Timestamp;
}

export interface AttendanceTable {
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  group_id: Uuid;
  date: ColumnType<string, string, string>;
  status: 'present' | 'absent' | 'late';
  marked_by: Uuid;
  notes: string | null;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface HomeworkTable {
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  group_id: Uuid;
  date: ColumnType<string, string, string>;
  status: 'not_submitted' | 'done' | 'not_done' | 'late';
  marked_by: Uuid;
  notes: string | null;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface ClassDaysTable {
  id: Uuid;
  tenant_id: Uuid;
  group_id: Uuid;
  date: ColumnType<string, string, string>;
  topic: string | null;
  homework: string | null;
  plan: 'cancelled' | 'moved' | 'extra' | null;
  new_date: ColumnType<string | null, string | null, string | null>;
  new_time: string | null;
  duration_minutes: number | null;
  plan_note: string | null;
  updated_by: Uuid;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface ExpensesTable {
  id: Uuid;
  tenant_id: Uuid;
  date: ColumnType<string, string, string>;
  category: 'rent' | 'staff' | 'printing' | 'transport' | 'other';
  amount: string;
  note: string | null;
  created_by: Uuid;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface AccessCodesTable {
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  scope: AccessScope;
  code_hmac: Buffer;
  code_enc: Buffer;
  active: Generated<boolean>;
  created_at: Timestamp;
  rotated_at: NullableTimestamp;
}

/** Per-tenant LAN exam HMAC secret versions (not synced); exactly one with retired_at null. */
export interface ExamLanSecretsTable {
  tenant_id: Uuid;
  version: number;
  secret_enc: string;
  created_at: Timestamp;
  retired_at: NullableTimestamp;
}

export interface FamilyDevicesTable {
  id: Uuid;
  tenant_id: Uuid;
  access_code_id: Uuid;
  token_hash: Buffer;
  device_name: string | null;
  last_seen_at: NullableTimestamp;
  revoked_at: NullableTimestamp;
  /** Phase 2d: FCM token; NULL = in-app only. Cleared everywhere by prune_push_token. */
  push_token: string | null;
  push_token_updated_at: NullableTimestamp;
  muted_kinds: Generated<string[]>;
  notifications_seen_at: NullableTimestamp;
}

export type NotificationRecipient = 'family' | 'staff';
export type NotificationAudience = 'parent' | 'student' | 'both';
export type DeliveryStatus = 'pending' | 'sent' | 'dead' | 'failed' | 'expired' | 'skipped';
export type DeliveryTarget = 'family_device' | 'staff_device';

/** Append-only for mudarris_app (SELECT, INSERT). Family rows: student_id + audience; staff rows: permission. */
export interface NotificationsTable {
  id: Uuid;
  tenant_id: Uuid;
  recipient: NotificationRecipient;
  student_id: Uuid | null;
  audience: NotificationAudience | null;
  permission: string | null;
  kind: string;
  title: string;
  body: string;
  /** jsonb object: write JSON.stringify(...). Never carries amounts. */
  data: ColumnType<Record<string, unknown>, string | undefined, string>;
  contains_money: Generated<boolean>;
  dedupe_key: string;
  created_at: Timestamp;
}

export interface NotificationDeliveriesTable {
  id: Uuid;
  tenant_id: Uuid;
  notification_id: Uuid;
  target: DeliveryTarget;
  /** family_devices.id or staff_devices.id (polymorphic, no FK). */
  device_id: Uuid;
  status: Generated<DeliveryStatus>;
  attempts: Generated<number>;
  next_attempt_at: Timestamp;
  /** A message to everybody at one hour: sent after what is happening now (0055). */
  can_wait: Generated<boolean>;
  claim_id: Uuid | null;
  claimed_until: NullableTimestamp;
  sent_at: NullableTimestamp;
  last_error: string | null;
  created_at: Timestamp;
}

export interface StaffDevicesTable {
  id: Uuid;
  tenant_id: Uuid;
  user_id: Uuid;
  push_token: string;
  platform: Generated<'android'>;
  device_name: string | null;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface AuditLogTable {
  id: Uuid;
  tenant_id: Uuid | null;
  actor_type: string;
  actor_id: Uuid | null;
  action: string;
  entity: string;
  entity_id: Uuid | null;
  data: unknown | null;
  at: Timestamp;
}

/** bigint: pg returns it as a string; convert with Number() at the service edge. */
type BigIntCol = ColumnType<string, string | number | undefined, string | number>;

export interface TenantSyncStateTable {
  tenant_id: Uuid;
  last_seq: BigIntCol;
}

/** Written only by the record_sync_change trigger. */
export interface SyncChangesTable {
  tenant_id: Uuid;
  seq: ColumnType<string, string | number, string | number>;
  entity: string;
  entity_id: Uuid;
  op: 'upsert' | 'delete';
}

/** Idempotency log of POST /sync/commands (applied + rejected; retry is never stored). */
export interface SyncCommandsTable {
  tenant_id: Uuid;
  command_id: Uuid;
  type: string;
  payload_hash: Buffer;
  actor_id: Uuid;
  client_ts: RequiredTimestamp;
  received_at: Timestamp;
  status: 'applied' | 'rejected';
  result: ColumnType<object, string, string>;
}

/** numeric(12,2): pg returns a decimal string such as "250.00"; write decimal strings. */
type Money = ColumnType<string, string, string>;
/** numeric(12,2) with a DB default. */
type MoneyWithDefault = ColumnType<string, string | undefined, string>;
/** `date` columns of the money tables: select them via to_char(..., 'YYYY-MM-DD'). */
type DateText = ColumnType<string, string, string>;

export interface BillingCalendarTable {
  tenant_id: Uuid;
  month: string;
  /** calendarRowId(month). */
  id: Uuid;
  /** smallint 0..100. */
  percent: number;
  updated_at: Timestamp;
}

export interface InvoicesTable {
  /** invoiceId(studentId, month). */
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  month: string;
  group_id: Uuid | null;
  mode: 'monthly' | 'per_session';
  session_count: number | null;
  /** jsonb PricingInputs: write JSON.stringify(...). */
  pricing: ColumnType<unknown, string, string>;
  gross: Money;
  discount: Money;
  adjustments_total: MoneyWithDefault;
  /** GENERATED ALWAYS AS (gross - discount + adjustments_total). */
  net: ColumnType<string, never, never>;
  collected: MoneyWithDefault;
  overpaid: MoneyWithDefault;
  last_reopen_ts: NullableTimestamp;
  status: ColumnType<'pending' | 'partial' | 'paid' | 'cancelled', 'pending' | 'partial' | 'paid' | 'cancelled' | undefined, 'pending' | 'partial' | 'paid' | 'cancelled'>;
  issued_on: DateText;
  due_on: DateText;
  origin: 'job' | 'payment' | 'attendance' | 'manual';
  cancelled_at: NullableTimestamp;
  cancel_reason: 'manual' | 'holiday' | 'no_sessions' | null;
  created_at: Timestamp;
  updated_at: Timestamp;
}

/** Append-only (the app role has SELECT, INSERT only). */
export interface PaymentEventsTable {
  /** The commandId that created the event. */
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  invoice_id: Uuid | null;
  month: string | null;
  kind: 'payment' | 'credit' | 'reopen' | 'refund';
  /** NULL exactly for reopen. */
  amount: ColumnType<string | null, string | null, never>;
  /** 'restore' = a money_conflict.resolve restore_payment event (R12), never sent by clients. */
  method: 'cash' | 'instapay' | 'wallet' | 'other' | 'restore' | null;
  note: string | null;
  /** Reopen only (required there, NULL otherwise): the `collected` the reopening device showed. */
  seen_collected: ColumnType<string | null, string | null | undefined, never>;
  /** Reopen only (R13, required there, NULL otherwise): the event ids its device saw, a jsonb array of uuid strings. */
  seen_event_ids: ColumnType<string[] | null, string | null | undefined, never>;
  /** Restore only (method 'restore', R13): the payment event of the same invoice it re-adds; unique (exactly once). */
  restores_event_id: ColumnType<Uuid | null, Uuid | null | undefined, never>;
  client_ts: RequiredTimestamp;
  effective_ts: RequiredTimestamp;
  received_at: Timestamp;
  actor_id: Uuid;
  updated_at: Timestamp;
}

export interface StudentCreditsTable {
  student_id: Uuid;
  tenant_id: Uuid;
  /** Signed. */
  balance: MoneyWithDefault;
  updated_at: Timestamp;
}

export interface MoneyConflictsTable {
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  invoice_id: Uuid | null;
  kind: 'overpayment' | 'voided_payment' | 'credit_overdrawn';
  amount: Money;
  payment_event_id: Uuid | null;
  status: ColumnType<'open' | 'resolved', 'open' | 'resolved' | undefined, 'open' | 'resolved'>;
  resolution: 'acknowledged' | 'payment_restored' | 'cleared' | null;
  resolved_by: Uuid | null;
  resolved_at: NullableTimestamp;
  /** R9: the derived amount a staff resolution accepted (acknowledged / payment_restored only); see InvoiceLedger.syncConflict. */
  acknowledged_amount: Money | null;
  /** voided_payment only (R13): the payment event ids the conflict covers (sorted). */
  event_ids: ColumnType<string[] | null, string | null | undefined, string | null>;
  /** voided_payment only (R13): the event ids staff acknowledged (resolution 'acknowledged'). */
  acknowledged_event_ids: ColumnType<string[] | null, string | null | undefined, string | null>;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface InvoiceAdjustmentsTable {
  id: Uuid;
  tenant_id: Uuid;
  invoice_id: Uuid;
  student_id: Uuid;
  month: string;
  kind: 'rules' | 'manual';
  /** Signed, never 0. */
  delta: Money;
  /** jsonb PricingInputs (rules only): write JSON.stringify(...). */
  proposed_pricing: ColumnType<unknown, string | null, string | null>;
  proposed_gross: string | null;
  proposed_discount: string | null;
  reason: 'student_changed' | 'group_changed' | 'rules_changed' | 'calendar_changed' | 'manual';
  note: string | null;
  /** An extra (0049): what the family reads. */
  title: ColumnType<string | null, string | null | undefined, string | null>;
  status: 'proposed' | 'confirmed' | 'dismissed' | 'superseded';
  /** NULL = system. */
  created_by: Uuid | null;
  decided_by: Uuid | null;
  decided_at: NullableTimestamp;
  created_at: Timestamp;
  updated_at: Timestamp;
}

// ---- Phase 6 (billing / growth). Money columns are numeric(10,2) decimal strings. ----
export type SubscriptionStatus = 'trial' | 'active' | 'past_due' | 'suspended' | 'cancelled';
/** cash and bank_transfer: recorded by a platform admin (0038), never by the gateway. */
type PaymentMethod = 'card' | 'wallet' | 'instapay' | 'cash' | 'bank_transfer';
type Nullable<T> = ColumnType<T | null, T | null | undefined, T | null>;

/** Managed from /admin/plans (0041). Read through PlanCatalog; written only by AdminPlansService. */
export interface PlansTable {
  code: string;
  name_ar: string;
  tagline: Generated<string>;
  is_recommended: Generated<boolean>;
  price_month_egp: string;
  price_year_egp: string;
  max_students: number | null;
  max_assistants: number;
  features: JsonCol<Record<string, unknown>>;
  /** False = hidden: not for sale, still renewed by whoever is on it. */
  is_active: Generated<boolean>;
  /** Breaks ties between plans of one price. */
  sort: Generated<number>;
}

/** One row (0041): the free trial and whether the website shows prices. */
export interface BillingSettingsTable {
  id: Generated<boolean>;
  trial_days: Generated<number>;
  trial_plan_code: string;
  prices_public: Generated<boolean>;
  updated_at: Timestamp;
}

export interface SubscriptionsTable {
  id: Uuid;
  tenant_id: Uuid;
  plan_code: string;
  interval: 'month' | 'year';
  price_egp: string;
  status: SubscriptionStatus;
  trial_ends_at: NullableTimestamp;
  current_period_start: NullableTimestamp;
  current_period_end: NullableTimestamp;
  payment_method: Nullable<PaymentMethod>;
  auto_renew: Generated<boolean>;
  cancel_at_period_end: Generated<boolean>;
  cancelled_at: NullableTimestamp;
  past_due_since: NullableTimestamp;
  credit_months: Generated<number>;
  created_at: Timestamp;
  updated_at: Timestamp;
}

export interface BillingCardsTable {
  id: Uuid;
  tenant_id: Uuid;
  subscription_id: Uuid;
  /** AES-256-GCM ciphertext. Never selected into an API response, never logged. */
  provider_token: string;
  last4: string;
  brand: string | null;
  fingerprint_hash: string | null;
  is_active: Generated<boolean>;
  created_at: Timestamp;
}

export interface BillingPaymentsTable {
  /** = merchant_order_id */
  id: Uuid;
  tenant_id: Uuid;
  subscription_id: Uuid;
  kind: 'initial' | 'renewal' | 'upgrade';
  plan_code: string;
  interval: 'month' | 'year';
  amount_egp: string;
  currency: Generated<string>;
  method: Nullable<PaymentMethod>;
  status: Generated<'pending' | 'success' | 'failed' | 'refunded'>;
  provider_order_id: string | null;
  provider_txn_id: string | null;
  error: string | null;
  raw: ColumnType<unknown, string | null | undefined, string | null>;
  created_at: Timestamp;
  paid_at: NullableTimestamp;
}

export interface BillingEventsTable {
  id: Uuid;
  tenant_id: Uuid | null;
  type: string;
  provider_event_id: string | null;
  payload: ColumnType<unknown, string | undefined, never>;
  created_at: Timestamp;
}

export interface ReferralRewardsTable {
  id: Uuid;
  referrer_tenant_id: Uuid;
  referred_tenant_id: Uuid;
  source: 'teacher' | 'family' | 'page';
  status: Generated<'pending' | 'granted' | 'held_fraud' | 'capped'>;
  months: Generated<number>;
  trigger_payment_id: Uuid | null;
  granted_at: NullableTimestamp;
  created_at: Timestamp;
}

export interface FamilyInviteLinksTable {
  tenant_id: Uuid;
  code: string;
  created_at: Timestamp;
}

export interface OnboardingMilestonesTable {
  tenant_id: Uuid;
  key: string;
  reached_at: Timestamp;
}

export interface LifecycleEventsTable {
  tenant_id: Uuid;
  kind: string;
  period_key: string;
  sent_at: Timestamp;
}

export interface TenantBillingSummaryTable {
  tenant_id: Uuid;
  plan_code: Nullable<string>;
  /** Mirrors plans.name_ar (0041), so devices show the name the admin gave. */
  plan_name: Nullable<string>;
  status: Generated<SubscriptionStatus>;
  trial_ends_at: NullableTimestamp;
  current_period_end: NullableTimestamp;
  active_students: Generated<number>;
  active_assistants: Generated<number>;
  max_students: number | null;
  max_assistants: number | null;
  updated_at: Timestamp;
}

export interface DB {
  tenants: TenantsTable;
  tenant_slug_history: TenantSlugHistoryTable;
  platform_admins: PlatformAdminsTable;
  platform_admin_sessions: PlatformAdminSessionsTable;
  staff_users: StaffUsersTable;
  memberships: MembershipsTable;
  refresh_tokens: RefreshTokensTable;
  password_reset_tokens: PasswordResetTokensTable;
  students: StudentsTable;
  teacher_profiles: TeacherProfilesTable;
  teacher_links: TeacherLinksTable;
  groups: GroupsTable;
  lessons: LessonsTable;
  lesson_aliases: LessonAliasesTable;
  question_bank: QuestionBankTable;
  exams: ExamsTable;
  exam_questions: ExamQuestionsTable;
  exam_results: ExamResultsTable;
  exam_result_submissions: ExamResultSubmissionsTable;
  essay_grade_events: EssayGradeEventsTable;
  exam_lan_secrets: ExamLanSecretsTable;
  attendance: AttendanceTable;
  homework: HomeworkTable;
  class_days: ClassDaysTable;
  expenses: ExpensesTable;
  pending_registrations: PendingRegistrationsTable;
  access_codes: AccessCodesTable;
  family_devices: FamilyDevicesTable;
  notifications: NotificationsTable;
  notification_deliveries: NotificationDeliveriesTable;
  staff_devices: StaffDevicesTable;
  audit_log: AuditLogTable;
  tenant_sync_state: TenantSyncStateTable;
  sync_changes: SyncChangesTable;
  sync_commands: SyncCommandsTable;
  billing_calendar: BillingCalendarTable;
  invoices: InvoicesTable;
  payment_events: PaymentEventsTable;
  student_credits: StudentCreditsTable;
  money_conflicts: MoneyConflictsTable;
  invoice_adjustments: InvoiceAdjustmentsTable;
  plans: PlansTable;
  billing_settings: BillingSettingsTable;
  consent_texts: ConsentTextsTable;
  consent_settings: ConsentSettingsTable;
  contact_settings: ContactSettingsTable;
  guardian_consents: GuardianConsentsTable;
  erasures: ErasuresTable;
  subscriptions: SubscriptionsTable;
  billing_cards: BillingCardsTable;
  billing_payments: BillingPaymentsTable;
  billing_events: BillingEventsTable;
  referral_rewards: ReferralRewardsTable;
  family_invite_links: FamilyInviteLinksTable;
  onboarding_milestones: OnboardingMilestonesTable;
  lifecycle_events: LifecycleEventsTable;
  tenant_billing_summary: TenantBillingSummaryTable;
}
