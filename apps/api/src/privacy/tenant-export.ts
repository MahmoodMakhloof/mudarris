import { sql, type Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { gradeLabelAr } from '../notifications/copy';
import { type Cell, type Sheet, workbook } from './xlsx';

/**
 * A teacher's own data as one Excel file: what he would need to go on without us, in his words, one sheet for each thing he
 * keeps. Runs inside withTenant, so every query sees his rows and nobody else's.
 */
interface Part<R> {
  name: string;
  columns: [title: string, width: number, value: (r: R) => Cell][];
  rows: (trx: Transaction<DB>) => Promise<R[]>;
}
const part = <R>(p: Part<R>): Part<never> => p as unknown as Part<never>;

const word = (words: Record<string, string>, key: string | null): Cell => (key === null ? null : (words[key] ?? key));
const money = (v: string | null): Cell => (v === null ? null : Number(v));

// The teacher's app says the same things in the same words (money_labels.dart, attendance_labels.dart and their like).
const STUDENT = { active: 'منتظم', inactive: 'متوقف', suspended: 'موقوف', deleted: 'محذوف' };
const GROUP = { active: 'شغالة', archived: 'مؤرشفة', deleted: 'محذوفة' };
const ATTENDANCE = { present: 'حاضر', absent: 'غائب', late: 'متأخر' };
const HOMEWORK = { done: 'تم', not_done: 'ماتعملش', late: 'متأخر', not_submitted: 'ماتسلّمش' };
const PLAN = { cancelled: 'اتلغت', moved: 'اتنقلت لـ', extra: 'حصة زيادة' };
const EXPENSE = { rent: 'إيجار', staff: 'مساعدين', printing: 'طباعة وورق', transport: 'مواصلات', other: 'حاجة تانية' };
const INVOICE = { pending: 'غير مسدد', partial: 'مسدد جزئيًا', paid: 'مسدد', cancelled: 'ملغاة' };
const EVENT = { payment: 'دفعة', credit: 'من المدفوع مقدم', refund: 'فلوس رجعت للطالب', reopen: 'إلغاء اللي اتحصّل قبلها' };
const METHOD = { cash: 'كاش', instapay: 'إنستا باي', wallet: 'محفظة', other: 'أخرى' };
const EXAM = { draft: 'مسودة', ready: 'جاهز', running: 'شغال', paused: 'متوقف مؤقتًا', finished: 'خلص', deleted: 'محذوف' };
const QUESTION = { mcq: 'اختيارات', numeric: 'رقم', essay: 'مقالي' };

const DAY = { saturday: 'السبت', sunday: 'الأحد', monday: 'الاتنين', tuesday: 'التلات', wednesday: 'الأربع', thursday: 'الخميس', friday: 'الجمعة' };

interface Slot { day: string; time: string; location?: string }
const slots = (v: Slot[] | null): string =>
  (v ?? []).map((s) => `${word(DAY, s.day)} ${s.time}${s.location ? ` (${s.location})` : ''}`).join('، ');

interface MarkRow { date: string; student: string; card: string; group_name: string; status: string; notes: string | null }
const marks = (name: string, table: 'attendance' | 'homework', words: Record<string, string>) =>
  part<MarkRow>({
    name,
    columns: [
      ['التاريخ', 12, (r) => r.date],
      ['الطالب', 28, (r) => r.student],
      ['كود البطاقة', 13, (r) => r.card],
      ['المجموعة', 24, (r) => r.group_name],
      ['الحالة', 12, (r) => word(words, r.status)],
      ['ملاحظات', 30, (r) => r.notes],
    ],
    rows: async (trx) =>
      (
        await sql<MarkRow>`
          select to_char(m.date, 'YYYY-MM-DD') as date, s.name as student, s.card_code as card, g.name as group_name, m.status, m.notes
          from ${sql.table(table)} m
          join students s on s.tenant_id = m.tenant_id and s.id = m.student_id
          join groups g on g.tenant_id = m.tenant_id and g.id = m.group_id
          order by m.date, g.name, s.name, m.id`.execute(trx)
      ).rows,
  });

interface StudentRow {
  name: string; card: string; phone: string | null; parent_name: string | null; parent_phone: string | null; group_name: string | null;
  joined: string | null; status: string; fee: string | null; discount_type: string; discount: string; is_percent: boolean;
  exemption: string | null; notes: string | null;
}
const discount = (r: StudentRow): Cell => {
  if (r.discount_type === 'free') return 'معفي';
  if (r.discount_type === 'none' || Number(r.discount) === 0) return null;
  return `${Number(r.discount)}${r.is_percent ? '%' : ' ج.م'}`;
};

interface ClassRow {
  date: string; group_name: string; topic: string | null; homework: string | null; plan: string | null; new_date: string | null;
  new_time: string | null; note: string | null;
}
interface ExpenseRow { date: string; category: string; amount: string; note: string | null; by: string }
interface GroupRow {
  name: string; subject: string; grade: string; schedule: Slot[] | null; mode: string; month: string; session: string; pay_every: number;
  charge_absence: boolean; status: string;
}
interface InvoiceRow {
  month: string; student: string; group_name: string | null; gross: string; discount: string; adjustments: string; extras: string | null; net: string;
  collected: string; due: string; status: string;
}
interface EventRow { at: string; student: string; month: string | null; kind: string; amount: string | null; method: string | null; by: string; note: string | null }
interface ExamRow { date: string; title: string; group_name: string; subject: string; kind: string; status: string; marks: string }
interface ResultRow { date: string; title: string; student: string; card: string; score: string; total: string; percentage: string; rank: number | null }
interface QuestionRow {
  lesson: string | null; type: string; text: string | null; has_image: boolean; options: string[] | null; correct: number[] | null;
  accepted: string[] | null; marks: string; explanation: string | null;
}

const PARTS: Part<never>[] = [
  part<StudentRow>({
    name: 'الطلاب',
    columns: [
      ['الاسم', 28, (r) => r.name],
      ['كود البطاقة', 13, (r) => r.card],
      ['الموبايل', 14, (r) => r.phone],
      ['ولي الأمر', 24, (r) => r.parent_name],
      ['موبايل ولي الأمر', 16, (r) => r.parent_phone],
      ['المجموعة', 24, (r) => r.group_name],
      ['بدأ يوم', 12, (r) => r.joined],
      ['الحالة', 10, (r) => word(STUDENT, r.status)],
      ['سعر خاص في الشهر', 16, (r) => money(r.fee)],
      ['الخصم', 10, discount],
      ['سبب الإعفاء', 18, (r) => r.exemption],
      ['ملاحظات', 36, (r) => r.notes],
    ],
    rows: async (trx) =>
      (
        await sql<StudentRow>`
          select s.name, s.card_code as card, s.phone, s.parent_name, s.parent_phone, g.name as group_name,
                 to_char(s.join_date, 'YYYY-MM-DD') as joined, case when s.deleted_at is null then s.status else 'deleted' end as status,
                 s.custom_monthly_fee as fee, s.discount_type, s.discount_value as discount, s.discount_is_percent as is_percent,
                 s.exemption_reason as exemption, s.notes
          from students s left join groups g on g.tenant_id = s.tenant_id and g.id = s.group_id
          order by s.deleted_at is not null, s.name, s.id`.execute(trx)
      ).rows,
  }),
  part<GroupRow>({
    name: 'المجموعات',
    columns: [
      ['الاسم', 28, (r) => r.name],
      ['المادة', 14, (r) => r.subject],
      ['الصف', 22, (r) => gradeLabelAr(r.grade)],
      ['المواعيد', 40, (r) => slots(r.schedule)],
      ['الحساب', 12, (r) => (r.mode === 'per_session' ? 'بالحصة' : 'بالشهر')],
      ['سعر الشهر', 11, (r) => money(r.month)],
      ['سعر الحصة', 11, (r) => money(r.session)],
      ['بيدفع كل كام حصة', 16, (r) => (r.mode === 'per_session' ? r.pay_every : null)],
      ['الغياب بيتحسب', 14, (r) => (r.mode === 'per_session' ? (r.charge_absence ? 'أيوه' : 'لا') : null)],
      ['الحالة', 10, (r) => word(GROUP, r.status)],
    ],
    rows: async (trx) =>
      (
        await sql<GroupRow>`
          select name, subject, grade_year as grade, schedule, billing_mode as mode, price_per_month as month,
                 price_per_session as session, sessions_per_payment as pay_every, charge_absence, status
          from groups order by status = 'deleted', sort_order, name, id`.execute(trx)
      ).rows,
  }),
  marks('الحضور', 'attendance', ATTENDANCE),
  marks('الواجب', 'homework', HOMEWORK),
  part<ClassRow>({
    name: 'الحصص',
    columns: [
      ['التاريخ', 12, (r) => r.date],
      ['المجموعة', 24, (r) => r.group_name],
      ['اتشرح إيه', 40, (r) => r.topic],
      ['الواجب', 50, (r) => r.homework],
      ['الميعاد', 24, (r) => (r.plan === null ? null : [word(PLAN, r.plan), r.new_date, r.new_time].filter(Boolean).join(' '))],
      ['ملاحظات', 30, (r) => r.note],
    ],
    rows: async (trx) =>
      (
        await sql<ClassRow>`
          select to_char(c.date, 'YYYY-MM-DD') as date, g.name as group_name, c.topic, c.homework, c.plan,
                 to_char(c.new_date, 'YYYY-MM-DD') as new_date, c.new_time, c.plan_note as note
          from class_days c join groups g on g.tenant_id = c.tenant_id and g.id = c.group_id
          order by c.date, g.name, c.id`.execute(trx)
      ).rows,
  }),
  part<InvoiceRow>({
    name: 'الفواتير',
    columns: [
      ['الشهر', 10, (r) => r.month],
      ['الطالب', 28, (r) => r.student],
      ['المجموعة', 24, (r) => r.group_name],
      ['المبلغ', 11, (r) => money(r.gross)],
      ['الخصم', 11, (r) => money(r.discount)],
      ['تعديلات', 11, (r) => money(r.adjustments)],
      ['مبالغ إضافية', 30, (r) => r.extras],
      ['المطلوب', 11, (r) => money(r.net)],
      ['اتحصّل', 11, (r) => money(r.collected)],
      ['آخر ميعاد', 12, (r) => r.due],
      ['الحالة', 13, (r) => word(INVOICE, r.status)],
    ],
    rows: async (trx) =>
      (
        await sql<InvoiceRow>`
          select i.month, s.name as student, g.name as group_name, i.gross, i.discount, i.adjustments_total as adjustments, i.net,
                 (select string_agg(a.title || ' ' || trim_scale(a.delta), '، ' order by a.created_at, a.id) from invoice_adjustments a
                  where a.tenant_id = i.tenant_id and a.invoice_id = i.id and a.title is not null and a.status = 'confirmed') as extras,
                 i.collected, to_char(i.due_on, 'YYYY-MM-DD') as due, i.status
          from invoices i
          join students s on s.tenant_id = i.tenant_id and s.id = i.student_id
          left join groups g on g.tenant_id = i.tenant_id and g.id = i.group_id
          order by i.month, s.name, i.id`.execute(trx)
      ).rows,
  }),
  part<EventRow>({
    name: 'المدفوعات',
    columns: [
      ['الوقت', 17, (r) => r.at],
      ['الطالب', 28, (r) => r.student],
      ['عن شهر', 10, (r) => r.month],
      ['الحركة', 24, (r) => word(EVENT, r.kind)],
      ['المبلغ', 11, (r) => money(r.amount)],
      ['الطريقة', 12, (r) => word(METHOD, r.method)],
      ['سجّلها', 20, (r) => r.by],
      ['ملاحظات', 30, (r) => r.note],
    ],
    rows: async (trx) =>
      (
        await sql<EventRow>`
          select to_char(e.effective_ts at time zone p.timezone, 'YYYY-MM-DD HH24:MI') as at, s.name as student, e.month, e.kind,
                 e.amount, e.method, u.display_name as by, e.note
          from payment_events e
          join teacher_profiles p on p.tenant_id = e.tenant_id
          join students s on s.tenant_id = e.tenant_id and s.id = e.student_id
          join staff_users u on u.id = e.actor_id
          order by e.effective_ts, e.id`.execute(trx)
      ).rows,
  }),
  part<ExpenseRow>({
    name: 'المصروفات',
    columns: [
      ['التاريخ', 12, (r) => r.date],
      ['البند', 16, (r) => word(EXPENSE, r.category)],
      ['المبلغ', 11, (r) => money(r.amount)],
      ['ملاحظات', 40, (r) => r.note],
      ['سجّلها', 20, (r) => r.by],
    ],
    rows: async (trx) =>
      (
        await sql<ExpenseRow>`
          select to_char(e.date, 'YYYY-MM-DD') as date, e.category, e.amount, e.note, u.display_name as by
          from expenses e join staff_users u on u.id = e.created_by
          order by e.date, e.id`.execute(trx)
      ).rows,
  }),
  part<ExamRow>({
    name: 'الامتحانات',
    columns: [
      ['التاريخ', 12, (r) => r.date],
      ['الامتحان', 30, (r) => r.title],
      ['المجموعة', 24, (r) => r.group_name],
      ['المادة', 14, (r) => r.subject],
      ['نوعه', 10, (r) => (r.kind === 'online' ? 'أونلاين' : 'ورقي')],
      ['من كام', 9, (r) => money(r.marks)],
      ['الحالة', 13, (r) => word(EXAM, r.status)],
    ],
    rows: async (trx) =>
      (
        await sql<ExamRow>`
          select to_char(e.exam_date, 'YYYY-MM-DD') as date, e.title, g.name as group_name, e.subject, e.kind, e.status,
                 coalesce(e.paper_total, e.marks_pool) as marks
          from exams e join groups g on g.tenant_id = e.tenant_id and g.id = e.group_id
          order by e.exam_date, e.title, e.id`.execute(trx)
      ).rows,
  }),
  part<ResultRow>({
    name: 'الدرجات',
    columns: [
      ['التاريخ', 12, (r) => r.date],
      ['الامتحان', 30, (r) => r.title],
      ['الطالب', 28, (r) => r.student],
      ['كود البطاقة', 13, (r) => r.card],
      ['الدرجة', 9, (r) => money(r.score)],
      ['من', 9, (r) => money(r.total)],
      ['النسبة %', 10, (r) => money(r.percentage)],
      ['الترتيب', 9, (r) => r.rank],
    ],
    rows: async (trx) =>
      (
        await sql<ResultRow>`
          select to_char(e.exam_date, 'YYYY-MM-DD') as date, e.title, s.name as student, s.card_code as card,
                 r.effective_score as score, r.total_marks as total, r.percentage, r.rank
          from exam_results r
          join exams e on e.tenant_id = r.tenant_id and e.id = r.exam_id
          join students s on s.tenant_id = r.tenant_id and s.id = r.student_id
          where r.source is not null and e.status <> 'deleted'
          order by e.exam_date, e.title, e.id, r.rank nulls last, s.name`.execute(trx)
      ).rows,
  }),
  part<QuestionRow>({
    name: 'بنك الأسئلة',
    columns: [
      ['الدرس', 24, (r) => r.lesson],
      ['النوع', 10, (r) => word(QUESTION, r.type)],
      ['السؤال', 50, (r) => [r.text, r.has_image ? '(معاه صورة)' : null].filter(Boolean).join(' ')],
      ['الاختيارات', 40, (r) => r.options?.join(' | ') ?? null],
      ['الإجابة', 24, (r) => r.accepted?.join(' أو ') ?? r.correct?.map((i) => r.options?.[i] || `اختيار ${i + 1}`).join(' أو ') ?? null],
      ['الدرجة', 9, (r) => money(r.marks)],
      ['الشرح', 40, (r) => r.explanation],
    ],
    rows: async (trx) =>
      (
        await sql<QuestionRow>`
          select l.name as lesson, q.type, q.text, q.image_id is not null as has_image, q.options, q.correct_options as correct,
                 q.accepted_answers as accepted, q.default_marks as marks, q.explanation
          from question_bank q left join lessons l on l.tenant_id = q.tenant_id and l.id = q.lesson_id
          where q.deleted_at is null
          order by l.sort_order nulls last, l.name, q.created_at, q.id`.execute(trx)
      ).rows,
  }),
];

export async function exportTenant(trx: Transaction<DB>): Promise<Buffer> {
  const sheets: Sheet[] = [];
  for (const p of PARTS) {
    const rows = await p.rows(trx);
    sheets.push({
      name: p.name,
      columns: p.columns.map(([title, width]) => ({ title, width })),
      rows: rows.map((r) => p.columns.map(([, , value]) => value(r))),
    });
  }
  return workbook(sheets);
}
