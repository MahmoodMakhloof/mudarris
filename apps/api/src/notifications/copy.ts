/** Pure Arabic notification copy. Money arrives as decimal strings ("250.00") and is rendered as-is. */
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

const ATTENDANCE_LABEL = { present: 'حاضر', late: 'متأخر', absent: 'غائب' } as const;
export const HOMEWORK_LABEL = { done: 'تم التسليم', not_submitted: 'لم يُسلّم', not_done: 'غير مكتمل', late: 'تم التسليم متأخرًا' } as const;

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
      return { title: 'تسجيل غياب', body: `تم تسجيل غياب ${a.student} عن حصة ${teacherRef(t)} يوم ${d}`, containsMoney: false };
    }
    const late = a.status === 'late' ? ' (متأخر)' : '';
    return { title: 'تسجيل حضور', body: `تم تسجيل حضور ${a.student}${late} حصة ${teacherRef(t)} يوم ${d}`, containsMoney: false };
  },

  homework(_t: TeacherVoice, h: { student: string; date: string; status: 'not_submitted' | 'done' | 'not_done' | 'late' }): Rendered {
    return { title: 'الواجب', body: `واجب ${h.student} يوم ${arabicDate(h.date)}: ${HOMEWORK_LABEL[h.status]}`, containsMoney: false };
  },

  paymentRecorded(_t: TeacherVoice, p: { student: string; month: string; amount: string; remaining: string }): Rendered {
    const tail = p.remaining === '0.00' ? ' تم السداد بالكامل.' : ` المتبقي ${p.remaining} ج.م.`;
    return {
      title: 'تم استلام الدفع',
      body: `تم استلام ${p.amount} ج.م من مصروفات ${arabicMonth(p.month)} لـ${p.student}.${tail}`,
      containsMoney: true,
    };
  },

  examResult(_t: TeacherVoice, r: { student: string; examTitle: string; score: string; total: string; change: 'shown' | 'grade_changed' }): Rendered {
    return {
      title: r.change === 'grade_changed' ? 'تعديل نتيجة امتحان' : 'نتيجة امتحان',
      body: `${r.student} — ${r.examTitle}: ${r.score} من ${r.total}`,
      containsMoney: false,
    };
  },

  dailySummary(
    t: TeacherVoice,
    s: {
      student: string;
      date: string;
      audience: 'parent' | 'student';
      attendance: 'present' | 'late' | 'absent' | null;
      homework: string[];
      results: { examTitle: string; score: string; total: string }[];
      dues: { month: string; remaining: string }[];
    },
  ): Rendered {
    const lines = [`ملخص يوم ${arabicDate(s.date)} — ${s.student}`];
    if (s.attendance) lines.push(`الحضور: ${ATTENDANCE_LABEL[s.attendance]}`);
    if (s.homework.length) lines.push(`الواجب: ${s.homework.join('، ')}`);
    for (const r of s.results) lines.push(`الامتحانات: ${r.examTitle} ${r.score} من ${r.total}`);
    const dues = s.audience === 'parent' ? s.dues : [];
    for (const d of dues) lines.push(`مصروفات مستحقة: ${arabicMonth(d.month)} — المتبقي ${d.remaining} ج.م`);
    lines.push(`${teacherRef(t)} ${t.gender === 'female' ? 'تتمنى' : 'يتمنى'} لكم يومًا سعيدًا`);
    return { title: 'ملخص اليوم', body: truncateLines(lines), containsMoney: dues.length > 0 };
  },

  pendingRegistration(r: { name: string; gradeYear: string }): Rendered {
    return { title: 'طلب تسجيل جديد', body: `${r.name} — ${gradeLabelAr(r.gradeYear)}`, containsMoney: false };
  },

  planLimit(): Rendered {
    return { title: 'تجاوزت حد خطتك', body: 'عدد الطلاب عدّى حد خطتك الحالية. رقّي خطتك عشان تقدر تضيف طلاب جدد.', containsMoney: false };
  },
};
