import { GRADES } from '../common/egypt';
import { Permission } from '../permissions/permission.enum';
import { amountText, arabicClock, arabicDate, arabicMonth, copy, gradeLabelAr, markText, teacherRef, type TeacherVoice } from './copy';
import { CHANNEL, FAMILY_KINDS, STAFF_KINDS, STAFF_KIND_PERMISSION } from './kinds';

const mister: TeacherVoice = { honorific: 'mister', gender: 'male', displayName: 'أحمد' };
const ustaza: TeacherVoice = { honorific: 'ustaza', gender: 'female', displayName: 'سارة' };

describe('kinds', () => {
  it('maps every kind to a channel and staff kinds to permissions', () => {
    for (const k of [...FAMILY_KINDS, ...STAFF_KINDS]) expect(['money', 'school', 'staff']).toContain(CHANNEL[k]);
    expect(STAFF_KIND_PERMISSION.pending_registration).toBe(Permission.ViewStudents);
    expect(STAFF_KIND_PERMISSION.plan_limit).toBe(Permission.ManageSettings);
    expect(copy.planLimit()).toMatchObject({ title: 'عدّيت حد باقتك', containsMoney: false });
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
  it('money and marks as people write them', () => {
    expect(['0.00', '60.00', '250.50', '1250.00', '1234567.05'].map(amountText)).toEqual(['0', '60', '250.50', '1,250', '1,234,567.05']);
    expect(['17.00', '17.50', '0.00', '100.00', '8.25', '20'].map(markText)).toEqual(['17', '17.5', '0', '100', '8.25', '20']);
  });
  it('labels all 12 grades', () => {
    for (const g of GRADES) expect(gradeLabelAr(g)).toMatch(/^الصف /);
    expect(gradeLabelAr('1st_secondary')).toBe('الصف الأول الثانوي');
  });
});

describe('attendance', () => {
  const base = { student: 'علي', date: '2026-11-30' };
  it('present / late / absent', () => {
    expect(copy.attendance(mister, { ...base, status: 'present' })).toEqual({ title: 'تسجيل حضور', body: 'اتسجّل حضور علي في حصة مستر أحمد يوم الاثنين 30 نوفمبر', containsMoney: false });
    expect(copy.attendance(ustaza, { ...base, status: 'late' }).body).toBe('اتسجّل حضور علي (متأخر) في حصة أستاذة سارة يوم الاثنين 30 نوفمبر');
    const a = copy.attendance(mister, { ...base, status: 'absent' });
    expect(a.title).toBe('تسجيل غياب');
    expect(a.body).toBe('اتسجّل غياب علي عن حصة مستر أحمد يوم الاثنين 30 نوفمبر');
  });
});

describe('homework', () => {
  it('labels', () => {
    const labels = { done: 'اتسلّم', not_submitted: 'ماتسلّمش', not_done: 'ماتعملش', late: 'اتسلّم متأخر' } as const;
    for (const [status, label] of Object.entries(labels)) {
      const r = copy.homework(mister, { student: 'علي', date: '2026-11-30', status: status as keyof typeof labels });
      expect(r.title).toBe('الواجب');
      expect(r.body).toBe(`واجب علي يوم الاثنين 30 نوفمبر: ${label}`);
    }
  });
});

describe('a class', () => {
  const base = { date: '2026-12-26', newDate: null, newTime: null, note: null };

  it('the hour as people say it', () => {
    expect(['00:05', '09:00', '12:30', '18:30', '23:59'].map(arabicClock)).toEqual(['12:05 ص', '9:00 ص', '12:30 م', '6:30 م', '11:59 م']);
  });

  it('cancelled, moved to another day or hour, one more, and back', () => {
    expect(copy.classChange(mister, { ...base, plan: 'cancelled', note: 'عندي ظرف طارئ' }, null)).toEqual({
      title: 'حصة اتلغت',
      body: 'حصة مستر أحمد يوم السبت 26 ديسمبر اتلغت. عندي ظرف طارئ',
      containsMoney: false,
    });
    expect(copy.classChange(mister, { ...base, plan: 'moved', newDate: '2026-12-27', newTime: '18:30' }, null).body).toBe(
      'حصة مستر أحمد يوم السبت 26 ديسمبر بقت الأحد 27 ديسمبر الساعة 6:30 م.',
    );
    expect(copy.classChange(mister, { ...base, plan: 'moved', newDate: '2026-12-26', newTime: '20:00' }, null).body).toBe(
      'حصة مستر أحمد يوم السبت 26 ديسمبر بقت الساعة 8:00 م.',
    );
    expect(copy.classChange(mister, { ...base, plan: 'extra', newTime: '16:00' }, null).body).toBe('فيه حصة زيادة مع مستر أحمد يوم السبت 26 ديسمبر الساعة 4:00 م.');
    expect(copy.classChange(mister, { ...base, plan: null }, 'cancelled').body).toBe('حصة مستر أحمد يوم السبت 26 ديسمبر رجعت لميعادها العادي.');
    expect(copy.classChange(mister, { ...base, plan: null }, 'extra').body).toBe('الحصة الزيادة مع مستر أحمد يوم السبت 26 ديسمبر اتلغت.');
  });

  it('the homework, and a very long one is cut', () => {
    expect(copy.homeworkSet(mister, { date: '2026-12-26', homework: 'صفحة 40 من 1 لـ10' }).body).toBe('واجب حصة مستر أحمد يوم السبت 26 ديسمبر: صفحة 40 من 1 لـ10');
    const long = copy.homeworkSet(mister, { date: '2026-12-26', homework: 'س'.repeat(1000) }).body;
    expect(long.endsWith('…')).toBe(true);
    expect([...long].length).toBeLessThan(500);
  });
});

describe('paymentRecorded', () => {
  it('fully paid', () => {
    const r = copy.paymentRecorded(mister, { student: 'علي', month: '2026-11', amount: '250.00', remaining: '0.00' });
    expect(r.title).toBe('الدفعة وصلت');
    expect(r.body).toBe('وصلت دفعة 250 ج.م من مصاريف نوفمبر 2026 لـعلي. كده الشهر اتدفع كله.');
    expect(r.body.endsWith('كده الشهر اتدفع كله.')).toBe(true);
    expect(r.containsMoney).toBe(true);
  });
  it('remaining', () => {
    const r = copy.paymentRecorded(mister, { student: 'علي', month: '2026-11', amount: '100.00', remaining: '150.00' });
    expect(r.body).toBe('وصلت دفعة 100 ج.م من مصاريف نوفمبر 2026 لـعلي. المتبقي 150 ج.م.');
  });
});

describe('invoiceExtra', () => {
  const x = { student: 'علي', month: '2026-11', title: 'ملزمة الباب الأول', amount: '60.00' };
  it('says what it is and what is owed now', () => {
    const r = copy.invoiceExtra(mister, { ...x, remaining: '310.00' });
    expect(r.title).toBe('مبلغ إضافي');
    expect(r.body).toBe('اتضاف 60 ج.م على حساب علي في نوفمبر 2026: ملزمة الباب الأول. المطلوب دلوقتي 310 ج.م.');
    expect(r.containsMoney).toBe(true);
  });
  it('nothing is owed when credit was on the invoice', () => {
    expect(copy.invoiceExtra(mister, { ...x, remaining: '0.00' }).body).toBe('اتضاف 60 ج.م على حساب علي في نوفمبر 2026: ملزمة الباب الأول.');
  });
});

describe('examResult', () => {
  it('both titles', () => {
    const r = { student: 'علي', examTitle: 'امتحان الشهر', score: '17.00', total: '20.00' };
    const shown = copy.examResult(mister, { ...r, change: 'shown' });
    expect(shown.title).toBe('نتيجة امتحان');
    expect(shown.body).toBe('نتيجة علي في «امتحان الشهر»: 17 من 20');
    expect(shown.containsMoney).toBe(false);
    expect(copy.examResult(ustaza, { ...r, change: 'grade_changed' }).title).toBe('تعديل نتيجة امتحان');
  });
});

describe('dailySummary', () => {
  const s = {
    student: 'علي', date: '2026-11-30', attendance: 'late' as const,
    homework: ['اتسلّم', 'ماتعملش'], results: [{ examTitle: 'امتحان', score: '17.00', total: '20.00' }],
  };
  it('the day, male footer, and never money', () => {
    const r = copy.dailySummary(mister, s);
    expect(r.title).toBe('ملخص اليوم');
    expect(r.body.split('\n')).toEqual([
      'علي، الاثنين 30 نوفمبر',
      'الحضور: متأخر',
      'الواجب: اتسلّم، ماتعملش',
      'نتيجة «امتحان»: 17 من 20',
      'مستر أحمد بيتمنى لكم يوم سعيد',
    ]);
    expect(r.containsMoney).toBe(false);
  });
  it('what was taught and the homework in words, when the teacher wrote them', () => {
    const lines = copy.dailySummary(mister, { ...s, topic: 'المعادلات', homeworkText: 'صفحة 40' }).body.split('\n');
    expect(lines.slice(1, 5)).toEqual(['الحضور: متأخر', 'اتشرح: المعادلات', 'الواجب: اتسلّم، ماتعملش', 'واجب المرة الجاية: صفحة 40']);
  });
  it('female footer, optional lines omitted', () => {
    const r = copy.dailySummary(ustaza, { ...s, attendance: null, homework: [], results: [] });
    expect(r.body.split('\n')).toEqual(['علي، الاثنين 30 نوفمبر', 'أستاذة سارة بتتمنى لكم يوم سعيد']);
    expect(r.containsMoney).toBe(false);
  });
  it('attendance labels', () => {
    expect(copy.dailySummary(mister, { ...s, attendance: 'present' }).body).toContain('الحضور: حاضر');
    expect(copy.dailySummary(mister, { ...s, attendance: 'absent' }).body).toContain('الحضور: غائب');
  });
  it('truncates at line boundaries within limits', () => {
    const results = Array.from({ length: 200 }, (_, i) => ({ examTitle: `امتحان رقم ${i}`, score: '17.00', total: '20.00' }));
    const r = copy.dailySummary(mister, { ...s, results });
    expect([...r.body].length).toBeLessThanOrEqual(2000);
    expect(r.body.endsWith('…')).toBe(true);
    expect(r.body.startsWith('علي، ')).toBe(true);
    expect([...r.title].length).toBeLessThanOrEqual(200);
  });
});

describe('feesDue', () => {
  const f = { student: 'علي', months: ['2026-12'], remaining: '300.00', payBy: '2026-12-31', wallet: null, instapay: null };
  it('before the last day, with nowhere named to transfer to', () => {
    const r = copy.feesDue(mister, f);
    expect(r).toEqual({
      title: 'تذكير بالمصاريف',
      body: 'مصاريف ديسمبر 2026 لـعلي: المتبقي 300 ج.م. آخر ميعاد الخميس 31 ديسمبر. لو اتدفعت خلاص، بلّغوا مستر أحمد.',
      containsMoney: true,
    });
  });
  it('late, for two months, with where to transfer', () => {
    const r = copy.feesDue(ustaza, { ...f, months: ['2026-11', '2026-12'], remaining: '1250.00', payBy: null, wallet: '01012345678', instapay: 'sara@instapay' });
    expect(r.body).toBe(
      'مصاريف نوفمبر 2026 وديسمبر 2026 لـعلي: المتبقي 1,250 ج.م. للتحويل: محفظة 01012345678، أو إنستاباي sara@instapay. لو اتدفعت خلاص، بلّغوا أستاذة سارة.',
    );
  });
});

describe('pendingRegistration', () => {
  it('renders', () => {
    expect(copy.pendingRegistration({ name: 'علي', gradeYear: '1st_secondary', group: null })).toEqual({ title: 'طلب تسجيل جديد', body: 'علي، الصف الأول الثانوي', containsMoney: false });
    expect(copy.pendingRegistration({ name: 'علي', gradeYear: '1st_secondary', group: 'السبت والتلات' }).body).toBe('علي، الصف الأول الثانوي. عايز مجموعة السبت والتلات');
  });
});
