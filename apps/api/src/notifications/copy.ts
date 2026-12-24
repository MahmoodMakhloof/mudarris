/** Pure Arabic notification copy. Money and marks arrive as decimal strings ("250.00") and read as people write them. */
import type { Grade } from '../common/egypt';

export interface TeacherVoice {
  honorific: 'mister' | 'ustaz' | 'miss' | 'ustaza';
  gender: 'male' | 'female';
  displayName: string;
}
export interface Rendered {
  title: string;
  body: string;
  containsMoney: boolean;
}

const MAX_BODY = 2000;

const HONORIFIC_AR: Record<TeacherVoice['honorific'], string> = { mister: 'مستر', ustaz: 'أستاذ', miss: 'ميس', ustaza: 'أستاذة' };
const WEEKDAYS = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const MONTHS = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];

const GRADE_LABELS: Record<Grade, string> = {
  '1st_primary': 'الصف الأول الابتدائي',
  '2nd_primary': 'الصف الثاني الابتدائي',
  '3rd_primary': 'الصف الثالث الابتدائي',
  '4th_primary': 'الصف الرابع الابتدائي',
  '5th_primary': 'الصف الخامس الابتدائي',
  '6th_primary': 'الصف السادس الابتدائي',
  '1st_preparatory': 'الصف الأول الإعدادي',
  '2nd_preparatory': 'الصف الثاني الإعدادي',
  '3rd_preparatory': 'الصف الثالث الإعدادي',
  '1st_secondary': 'الصف الأول الثانوي',
  '2nd_secondary': 'الصف الثاني الثانوي',
  '3rd_secondary': 'الصف الثالث الثانوي',
};

export function gradeLabelAr(grade: string): string {
  return GRADE_LABELS[grade as Grade] ?? grade;
}

export function teacherRef(t: TeacherVoice): string {
  return `${HONORIFIC_AR[t.honorific]} ${t.displayName}`;
}

export function arabicDate(isoDate: string): string {
  const [y, m, d] = isoDate.split('-').map(Number);
  const weekday = WEEKDAYS[new Date(Date.UTC(y, m - 1, d)).getUTCDay()];
  return `${weekday} ${d} ${MONTHS[m - 1]}`;
}

export function arabicMonth(month: string): string {
  const [y, m] = month.split('-').map(Number);
  return `${MONTHS[m - 1]} ${y}`;
}

/** `1250.00` as `1,250`, `99.50` as it is. */
export function amountText(money: string): string {
  const [whole, frac = '00'] = money.split('.');
  return `${whole.replace(/\B(?=(\d{3})+$)/g, ',')}${frac === '00' ? '' : `.${frac}`}`;
}

/** `17.00` as `17`, `17.50` as `17.5`. */
export function markText(mark: string): string {
  return mark.includes('.') ? mark.replace(/\.?0+$/, '') : mark;
}

/** `18:30` as people say it: `6:30 م`. */
export function arabicClock(time: string): string {
  const [h, m] = time.split(':').map(Number);
  return `${h % 12 || 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'ص' : 'م'}`;
}

/** What a family is told about one class: a change of it, or that it is back as it was. */
export interface ClassPlan {
  plan: 'cancelled' | 'moved' | 'extra' | null;
  date: string;
  newDate: string | null;
  newTime: string | null;
  note: string | null;
}

/** A homework longer than this is read in the app. */
const MAX_HOMEWORK = 400;

const ATTENDANCE_LABEL = { present: 'حاضر', late: 'متأخر', absent: 'غائب' } as const;
export const HOMEWORK_LABEL = { done: 'اتسلّم', not_submitted: 'ماتسلّمش', not_done: 'ماتعملش', late: 'اتسلّم متأخر' } as const;

/** Keep whole lines while they fit, then end with an ellipsis line. */
function truncateLines(lines: string[]): string {
  const full = lines.join('\n');
  if ([...full].length <= MAX_BODY) return full;
  const kept: string[] = [];
  let len = 1; // reserve the trailing '…'
  for (const line of lines) {
    const add = [...line].length + (kept.length ? 1 : 0);
    if (len + add > MAX_BODY - 1) break;
    kept.push(line);
    len += add;
  }
  return `${kept.join('\n')}…`;
}

export const copy = {
  attendance(t: TeacherVoice, a: { student: string; date: string; status: 'present' | 'late' | 'absent' }): Rendered {
    const d = arabicDate(a.date);
    if (a.status === 'absent') {
      return { title: 'تسجيل غياب', body: `اتسجّل غياب ${a.student} عن حصة ${teacherRef(t)} يوم ${d}`, containsMoney: false };
    }
    const late = a.status === 'late' ? ' (متأخر)' : '';
    return { title: 'تسجيل حضور', body: `اتسجّل حضور ${a.student}${late} في حصة ${teacherRef(t)} يوم ${d}`, containsMoney: false };
  },

  homework(_t: TeacherVoice, h: { student: string; date: string; status: 'not_submitted' | 'done' | 'not_done' | 'late' }): Rendered {
    return { title: 'الواجب', body: `واجب ${h.student} يوم ${arabicDate(h.date)}: ${HOMEWORK_LABEL[h.status]}`, containsMoney: false };
  },

  homeworkSet(t: TeacherVoice, h: { date: string; homework: string }): Rendered {
    const text = [...h.homework].length > MAX_HOMEWORK ? `${[...h.homework].slice(0, MAX_HOMEWORK).join('')}…` : h.homework;
    return { title: 'واجب جديد', body: `واجب حصة ${teacherRef(t)} يوم ${arabicDate(h.date)}: ${text}`, containsMoney: false };
  },

  /** `was`: what the family was last told about this class, when it is `null` again now. */
  classChange(t: TeacherVoice, c: ClassPlan, was: ClassPlan['plan']): Rendered {
    const d = arabicDate(c.date);
    const who = teacherRef(t);
    const at = c.newTime ? ` الساعة ${arabicClock(c.newTime)}` : '';
    const note = c.note ? ` ${c.note}` : '';
    const say = (title: string, body: string): Rendered => ({ title, body: `${body}${note}`, containsMoney: false });
    switch (c.plan) {
      case 'cancelled':
        return say('حصة اتلغت', `حصة ${who} يوم ${d} اتلغت.`);
      case 'moved':
        return say('ميعاد حصة اتغيّر', `حصة ${who} يوم ${d} بقت${c.newDate !== c.date ? ` ${arabicDate(c.newDate!)}` : ''}${at}.`);
      case 'extra':
        return say('حصة زيادة', `فيه حصة زيادة مع ${who} يوم ${d}${at}.`);
      case null:
        return was === 'extra'
          ? say('حصة اتلغت', `الحصة الزيادة مع ${who} يوم ${d} اتلغت.`)
          : say('الحصة في ميعادها', `حصة ${who} يوم ${d} رجعت لميعادها العادي.`);
    }
  },

  paymentRecorded(_t: TeacherVoice, p: { student: string; month: string; amount: string; remaining: string }): Rendered {
    const tail = p.remaining === '0.00' ? ' كده الشهر اتدفع كله.' : ` المتبقي ${amountText(p.remaining)} ج.م.`;
    return {
      title: 'الدفعة وصلت',
      body: `وصلت دفعة ${amountText(p.amount)} ج.م من مصاريف ${arabicMonth(p.month)} لـ${p.student}.${tail}`,
      containsMoney: true,
    };
  },

  invoiceExtra(_t: TeacherVoice, x: { student: string; month: string; title: string; amount: string; remaining: string }): Rendered {
    const tail = x.remaining === '0.00' ? '' : ` المطلوب دلوقتي ${amountText(x.remaining)} ج.م.`;
    return {
      title: 'مبلغ إضافي',
      body: `اتضاف ${amountText(x.amount)} ج.م على حساب ${x.student} في ${arabicMonth(x.month)}: ${x.title}.${tail}`,
      containsMoney: true,
    };
  },

  /** `payBy`: the last day to pay, null when it has passed. */
  feesDue(t: TeacherVoice, f: { student: string; months: string[]; remaining: string; payBy: string | null; wallet: string | null; instapay: string | null }): Rendered {
    const to = [f.wallet && `محفظة ${f.wallet}`, f.instapay && `إنستاباي ${f.instapay}`].filter((v) => v !== null && v !== '');
    return {
      title: 'تذكير بالمصاريف',
      body: [
        `مصاريف ${f.months.map(arabicMonth).join(' و')} لـ${f.student}: المتبقي ${amountText(f.remaining)} ج.م.`,
        f.payBy && `آخر ميعاد ${arabicDate(f.payBy)}.`,
        to.length > 0 && `للتحويل: ${to.join('، أو ')}.`,
        `لو اتدفعت خلاص، بلّغوا ${teacherRef(t)}.`,
      ]
        .filter(Boolean)
        .join(' '),
      containsMoney: true,
    };
  },

  examResult(_t: TeacherVoice, r: { student: string; examTitle: string; score: string; total: string; change: 'shown' | 'grade_changed' }): Rendered {
    return {
      title: r.change === 'grade_changed' ? 'تعديل نتيجة امتحان' : 'نتيجة امتحان',
      body: `نتيجة ${r.student} في «${r.examTitle}»: ${markText(r.score)} من ${markText(r.total)}`,
      containsMoney: false,
    };
  },

  dailySummary(
    t: TeacherVoice,
    s: {
      student: string;
      date: string;
      attendance: 'present' | 'late' | 'absent' | null;
      homework: string[];
      /** What was taught and the homework in words, of the group's class today. */
      topic?: string | null;
      homeworkText?: string | null;
      results: { examTitle: string; score: string; total: string }[];
    },
  ): Rendered {
    const lines = [`${s.student}، ${arabicDate(s.date)}`];
    if (s.attendance) lines.push(`الحضور: ${ATTENDANCE_LABEL[s.attendance]}`);
    if (s.topic) lines.push(`اتشرح: ${s.topic}`);
    if (s.homework.length) lines.push(`الواجب: ${s.homework.join('، ')}`);
    if (s.homeworkText) lines.push(`واجب المرة الجاية: ${s.homeworkText}`);
    for (const r of s.results) lines.push(`نتيجة «${r.examTitle}»: ${markText(r.score)} من ${markText(r.total)}`);
    lines.push(`${teacherRef(t)} ${t.gender === 'female' ? 'بتتمنى' : 'بيتمنى'} لكم يوم سعيد`);
    return { title: 'ملخص اليوم', body: truncateLines(lines), containsMoney: false };
  },

  /** `group` is the one asked for on the form. */
  pendingRegistration(r: { name: string; gradeYear: string; group: string | null }): Rendered {
    const wish = r.group === null ? '' : `. عايز مجموعة ${r.group}`;
    return { title: 'طلب تسجيل جديد', body: `${r.name}، ${gradeLabelAr(r.gradeYear)}${wish}`, containsMoney: false };
  },

  planLimit(): Rendered {
    return { title: 'عدّيت حد باقتك', body: 'عدد الطلاب عدّى حد باقتك الحالية. رقّي باقتك عشان تقدر تضيف طلاب جدد.', containsMoney: false };
  },
};
