import { GRADES } from '../common/egypt';
import { Permission } from '../permissions/permission.enum';
import { arabicDate, arabicMonth, copy, gradeLabelAr, teacherRef, type TeacherVoice } from './copy';
import { CHANNEL, FAMILY_KINDS, STAFF_KINDS, STAFF_KIND_PERMISSION } from './kinds';

const mister: TeacherVoice = { honorific: 'mister', gender: 'male', displayName: 'أحمد' };
const ustaza: TeacherVoice = { honorific: 'ustaza', gender: 'female', displayName: 'سارة' };

describe('kinds', () => {
  it('maps every kind to a channel and staff kinds to permissions', () => {
    for (const k of [...FAMILY_KINDS, ...STAFF_KINDS]) expect(['money', 'school', 'staff']).toContain(CHANNEL[k]);
    expect(STAFF_KIND_PERMISSION.pending_registration).toBe(Permission.ViewStudents);
    expect(STAFF_KIND_PERMISSION.plan_limit).toBe(Permission.ManageSettings);
    expect(copy.planLimit()).toMatchObject({ title: 'تجاوزت حد خطتك', containsMoney: false });
  });
});

describe('teacherRef / dates', () => {
  it('renders honorifics', () => {
    expect(teacherRef(mister)).toBe('مستر أحمد');
    expect(teacherRef({ ...mister, honorific: 'ustaz' })).toBe('أستاذ أحمد');
    expect(teacherRef({ ...ustaza, honorific: 'miss' })).toBe('ميس سارة');
    expect(teacherRef(ustaza)).toBe('أستاذة سارة');
  });
  it('formats dates and months', () => {
    expect(arabicDate('2026-11-30')).toBe('الاثنين 30 نوفمبر');
    expect(arabicMonth('2027-01')).toBe('يناير 2027');
  });
  it('labels all 12 grades', () => {
    for (const g of GRADES) expect(gradeLabelAr(g)).toMatch(/^الصف /);
    expect(gradeLabelAr('1st_secondary')).toBe('الصف الأول الثانوي');
  });
});

describe('attendance', () => {
  const base = { student: 'علي', date: '2026-11-30' };
  it('present / late / absent', () => {
    expect(copy.attendance(mister, { ...base, status: 'present' })).toEqual({ title: 'تسجيل حضور', body: 'تم تسجيل حضور علي حصة مستر أحمد يوم الاثنين 30 نوفمبر', containsMoney: false });
    expect(copy.attendance(ustaza, { ...base, status: 'late' }).body).toBe('تم تسجيل حضور علي (متأخر) حصة أستاذة سارة يوم الاثنين 30 نوفمبر');
    const a = copy.attendance(mister, { ...base, status: 'absent' });
    expect(a.title).toBe('تسجيل غياب');
    expect(a.body).toBe('تم تسجيل غياب علي عن حصة مستر أحمد يوم الاثنين 30 نوفمبر');
  });
});

describe('homework', () => {
  it('labels', () => {
    const labels = { done: 'تم التسليم', not_submitted: 'لم يُسلّم', not_done: 'غير مكتمل', late: 'تم التسليم متأخرًا' } as const;
    for (const [status, label] of Object.entries(labels)) {
      const r = copy.homework(mister, { student: 'علي', date: '2026-11-30', status: status as keyof typeof labels });
      expect(r.title).toBe('الواجب');
      expect(r.body).toBe(`واجب علي يوم الاثنين 30 نوفمبر: ${label}`);
    }
  });
});

describe('paymentRecorded', () => {
  it('fully paid', () => {
    const r = copy.paymentRecorded(mister, { student: 'علي', month: '2026-11', amount: '250.00', remaining: '0.00' });
    expect(r.title).toBe('تم استلام الدفع');
    expect(r.body).toBe('تم استلام 250.00 ج.م من مصروفات نوفمبر 2026 لـعلي. تم السداد بالكامل.');
    expect(r.body.endsWith('تم السداد بالكامل.')).toBe(true);
    expect(r.containsMoney).toBe(true);
  });
  it('remaining', () => {
    const r = copy.paymentRecorded(mister, { student: 'علي', month: '2026-11', amount: '100.00', remaining: '150.00' });
    expect(r.body).toBe('تم استلام 100.00 ج.م من مصروفات نوفمبر 2026 لـعلي. المتبقي 150.00 ج.م.');
  });
});

describe('examResult', () => {
  it('both titles', () => {
    const r = { student: 'علي', examTitle: 'امتحان الشهر', score: '17.00', total: '20.00' };
    const shown = copy.examResult(mister, { ...r, change: 'shown' });
    expect(shown.title).toBe('نتيجة امتحان');
    expect(shown.body).toBe('علي — امتحان الشهر: 17.00 من 20.00');
    expect(shown.containsMoney).toBe(false);
    expect(copy.examResult(ustaza, { ...r, change: 'grade_changed' }).title).toBe('تعديل نتيجة امتحان');
  });
});

describe('dailySummary', () => {
  const s = {
    student: 'علي', date: '2026-11-30', audience: 'parent' as const, attendance: 'late' as const,
    homework: ['تم التسليم', 'غير مكتمل'], results: [{ examTitle: 'امتحان', score: '17.00', total: '20.00' }],
    dues: [{ month: '2026-11', remaining: '150.00' }],
  };
  it('parent, male footer', () => {
    const r = copy.dailySummary(mister, s);
    expect(r.title).toBe('ملخص اليوم');
    expect(r.body.split('\n')).toEqual([
      'ملخص يوم الاثنين 30 نوفمبر — علي',
      'الحضور: متأخر',
      'الواجب: تم التسليم، غير مكتمل',
      'الامتحانات: امتحان 17.00 من 20.00',
      'مصروفات مستحقة: نوفمبر 2026 — المتبقي 150.00 ج.م',
      'مستر أحمد يتمنى لكم يومًا سعيدًا',
    ]);
    expect(r.containsMoney).toBe(true);
  });
  it('female footer, optional lines omitted', () => {
    const r = copy.dailySummary(ustaza, { ...s, attendance: null, homework: [], results: [], dues: [] });
    expect(r.body.split('\n')).toEqual(['ملخص يوم الاثنين 30 نوفمبر — علي', 'أستاذة سارة تتمنى لكم يومًا سعيدًا']);
    expect(r.containsMoney).toBe(false);
  });
  it('attendance labels', () => {
    expect(copy.dailySummary(mister, { ...s, attendance: 'present' }).body).toContain('الحضور: حاضر');
    expect(copy.dailySummary(mister, { ...s, attendance: 'absent' }).body).toContain('الحضور: غائب');
  });
  it('student audience hides dues', () => {
    const r = copy.dailySummary(mister, { ...s, audience: 'student' });
    expect(r.body).not.toContain('مصروفات');
    expect(r.body).not.toContain('ج.م');
    expect(r.containsMoney).toBe(false);
  });
  it('truncates at line boundaries within limits', () => {
    const results = Array.from({ length: 200 }, (_, i) => ({ examTitle: `امتحان رقم ${i}`, score: '17.00', total: '20.00' }));
    const r = copy.dailySummary(mister, { ...s, results });
    expect([...r.body].length).toBeLessThanOrEqual(2000);
    expect(r.body.endsWith('…')).toBe(true);
    expect(r.body.startsWith('ملخص يوم')).toBe(true);
    expect([...r.title].length).toBeLessThanOrEqual(200);
  });
});

describe('pendingRegistration', () => {
  it('renders', () => {
    expect(copy.pendingRegistration({ name: 'علي', gradeYear: '1st_secondary' })).toEqual({ title: 'طلب تسجيل جديد', body: 'علي — الصف الأول الثانوي', containsMoney: false });
  });
});
