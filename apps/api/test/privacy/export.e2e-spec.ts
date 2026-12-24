import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { examQuestionId } from '../../src/exams/exam-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { mcqSpec, seedExam, seedQuestions } from '../support/exams';
import { currentCairoMonth } from '../support/money';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

/** Read by a program that shares no code with the writer: {sheet: [row, …]}, the first row its titles. */
const READER = `
import json, sys, zipfile, xml.etree.ElementTree as ET
z = zipfile.ZipFile(sys.argv[1]); ns = {'m': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
names = [s.get('name') for s in ET.fromstring(z.read('xl/workbook.xml')).find('m:sheets', ns)]
def value(c):
    if c.get('t') == 'inlineStr': return c.find('m:is/m:t', ns).text
    v = c.find('m:v', ns)
    return None if v is None else float(v.text)
print(json.dumps({n: [[value(c) for c in r] for r in ET.fromstring(z.read(f'xl/worksheets/sheet{i + 1}.xml')).find('m:sheetData', ns)] for i, n in enumerate(names)}))
`;

/** GET /account/export: a teacher's own data as one Excel file. */
describe('a copy of the data', () => {
  let tdb: TestDb;
  let app: INestApplication;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(() => tdb.truncate());

  const get = (token: string) =>
    request(app.getHttpServer())
      .get('/account/export')
      .set({ Authorization: `Bearer ${token}` })
      .buffer(true)
      .parse((res, done) => {
        const parts: Buffer[] = [];
        res.on('data', (c: Buffer) => parts.push(c));
        res.on('end', () => done(null, Buffer.concat(parts)));
      });
  function read(body: Buffer): Record<string, unknown[][]> {
    const dir = mkdtempSync(join(tmpdir(), 'export-'));
    try {
      writeFileSync(join(dir, 'a.xlsx'), body);
      return JSON.parse(execFileSync('python3', ['-I', '-c', READER, join(dir, 'a.xlsx')], { encoding: 'utf8' }));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  }
  const applied = async (token: string, type: string, payload: object) => {
    const r = (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
    expect({ type, r }).toMatchObject({ r: { status: 'applied' } });
  };

  it('has a sheet for each thing he keeps, in his words, and nothing of another teacher', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    await applied(b.accessToken, 'student.create', { id: randomUUID(), cardCode: 'BBBB2222', name: 'طالب حد تاني' });
    const [group, omar, gone] = [randomUUID(), randomUUID(), randomUUID()];
    const month = currentCairoMonth();
    await applied(t.accessToken, 'group.create', {
      id: group, name: 'سبت 5', subject: 'رياضيات', stage: 'secondary', gradeYear: '3rd_secondary', pricePerMonth: '200.00',
      schedule: [{ day: 'saturday', time: '17:00', durationMinutes: 90, location: 'السنتر' }, { day: 'tuesday', time: '17:00', durationMinutes: 90 }],
    });
    await applied(t.accessToken, 'student.create', {
      id: omar, cardCode: 'ABCD2345', name: 'عمر طارق', phone: '01012345678', parentName: 'طارق', parentPhone: '01112345678', groupId: group,
      joinDate: `${currentCairoMonth(-2)}-01`, discountType: 'custom', discountValue: '10', notes: '=SUM(1;2)',
    });
    await applied(t.accessToken, 'student.create', { id: gone, cardCode: 'GGGG2222', name: 'طالب مشي' });
    await applied(t.accessToken, 'entity.delete', { entity: 'student', id: gone });
    await applied(t.accessToken, 'attendance.mark', { studentId: omar, groupId: group, date: `${month}-01`, status: 'late', notes: 'الزحمة' });
    await applied(t.accessToken, 'homework.mark', { studentId: omar, groupId: group, date: `${month}-01`, status: 'done' });
    await applied(t.accessToken, 'payment.record', { studentId: omar, month, amount: '100.50', method: 'instapay', note: 'الباقي بكرة' });
    await applied(t.accessToken, 'class.log', { groupId: group, date: `${month}-01`, topic: 'المعادلات', homework: 'صفحة 40' });
    await applied(t.accessToken, 'class.plan', { groupId: group, date: `${month}-01`, plan: 'moved', newDate: `${month}-02`, newTime: '18:00' });
    await applied(t.accessToken, 'expense.save', { id: randomUUID(), date: `${month}-01`, category: 'rent', amount: '1500.00', note: 'القاعة' });
    const [q] = await seedQuestions(app, t.accessToken, [mcqSpec()]);
    const exam = await seedExam(app, t.accessToken, { groupId: group, questions: [q], status: 'finished' });
    await applied(t.accessToken, 'exam_result.submit', {
      examId: exam, studentId: omar, attempt: 0, revision: 1, status: 'submitted', startedAt: '2026-12-01T10:00:00.000Z',
      answers: [{ questionId: examQuestionId(exam, q), selectedOption: 1 }],
    });

    const r = await get(t.accessToken);
    expect(r.status).toBe(200);
    expect(r.headers['content-type']).toBe('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    expect(r.headers['cache-control']).toBe('no-store');
    const book = read(r.body as Buffer);
    expect(Object.keys(book)).toEqual(['الطلاب', 'المجموعات', 'الحضور', 'الواجب', 'الحصص', 'الفواتير', 'المدفوعات', 'المصروفات', 'الامتحانات', 'الدرجات', 'بنك الأسئلة']);
    const rows = (name: string) => book[name].slice(1).map((row) => Object.fromEntries(row.map((v, i) => [book[name][0][i] as string, v])));
    expect(rows('الطلاب')).toEqual([
      expect.objectContaining({
        الاسم: 'عمر طارق', 'كود البطاقة': 'ABCD2345', الموبايل: '01012345678', 'ولي الأمر': 'طارق', المجموعة: 'سبت 5',
        'بدأ يوم': `${currentCairoMonth(-2)}-01`, الحالة: 'منتظم', الخصم: '10%', ملاحظات: '=SUM(1;2)',
      }),
      expect.objectContaining({ الاسم: 'طالب مشي', الحالة: 'محذوف' }),
    ]);
    expect(rows('المجموعات')).toEqual([
      expect.objectContaining({ الصف: 'الصف الثالث الثانوي', المواعيد: 'السبت 17:00 (السنتر)، التلات 17:00', الحساب: 'بالشهر', 'سعر الشهر': 200, الحالة: 'شغالة' }),
    ]);
    expect(rows('الحضور')).toEqual([{ التاريخ: `${month}-01`, الطالب: 'عمر طارق', 'كود البطاقة': 'ABCD2345', المجموعة: 'سبت 5', الحالة: 'متأخر', ملاحظات: 'الزحمة' }]);
    expect(rows('الواجب')).toEqual([expect.objectContaining({ الحالة: 'تم' })]);
    expect(rows('الحصص')).toEqual([
      expect.objectContaining({ التاريخ: `${month}-01`, المجموعة: 'سبت 5', 'اتشرح إيه': 'المعادلات', الواجب: 'صفحة 40', الميعاد: `اتنقلت لـ ${month}-02 18:00` }),
    ]);
    expect(rows('المصروفات')).toEqual([expect.objectContaining({ البند: 'إيجار', المبلغ: 1500, ملاحظات: 'القاعة', سجّلها: 'Owner' })]);
    expect(rows('الفواتير')).toEqual(expect.arrayContaining([expect.objectContaining({ الشهر: month, الطالب: 'عمر طارق', المطلوب: 180, اتحصّل: 100.5, الحالة: 'مسدد جزئيًا' })]));
    expect(rows('المدفوعات')).toEqual([
      expect.objectContaining({ الطالب: 'عمر طارق', 'عن شهر': month, الحركة: 'دفعة', المبلغ: 100.5, الطريقة: 'إنستا باي', سجّلها: 'Owner', ملاحظات: 'الباقي بكرة' }),
    ]);
    expect(rows('الامتحانات')).toEqual([expect.objectContaining({ المجموعة: 'سبت 5', نوعه: 'أونلاين', 'من كام': 1, الحالة: 'خلص' })]);
    expect(rows('الدرجات')).toEqual([expect.objectContaining({ الطالب: 'عمر طارق', الدرجة: 1, من: 1, 'النسبة %': 100, الترتيب: 1 })]);
    expect(rows('بنك الأسئلة')).toEqual([expect.objectContaining({ النوع: 'اختيارات', السؤال: '2+2?', الاختيارات: '3 | 4 | 5 | 22', الإجابة: '4' })]);
    expect(JSON.stringify(book)).not.toContain('طالب حد تاني');
    expect((await tdb.owner.query("select count(*)::int as n from audit_log where action = 'account.exported' and tenant_id = $1", [t.tenantId])).rows[0].n).toBe(1);
  });

  it('is for whoever may take copies, works for a teacher with nothing yet, and is a few an hour', async () => {
    const t = await signupTeacher(app, 'c@mail.com');
    const cashier = await staffSession(app, t.accessToken, { email: 'k@mail.com', role: 'cashier' });
    const trusted = await staffSession(app, t.accessToken, { email: 's@mail.com', role: 'supervisor' });
    expect((await get(cashier)).status).toBe(403);
    expect((await get(trusted)).status).toBe(200);
    for (let i = 0; i < 5; i++) expect(Object.values(read((await get(t.accessToken)).body as Buffer)).every((rows) => rows.length === 1)).toBe(true);
    expect((await get(t.accessToken)).status).toBe(429);
  });
});
