import { randomUUID } from 'node:crypto';
import { PATH_METADATA, METHOD_METADATA } from '@nestjs/common/constants';
import { RequestMethod, INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { FAMILY_EXAMS_SOURCE, type FamilyExamDetail, type FamilyExamResultSummary, type FamilyExamsSource } from '../../src/family/exams.source';
import { loadEnv } from '../../src/config/env';
import { FamilyController } from '../../src/family/family.controller';
import { AMOUNT_KEYS } from '../../src/family/views/money.student';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { amountLeaks, deepStrings, familyGet, familyToken } from '../support/family';
import { invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const FAMILY_GET_ROUTES = ['/family/me', '/family/home', '/family/teacher', '/family/student', '/family/attendance', '/family/homework', '/family/classes', '/family/money', '/family/exams', '/family/notifications', '/family/notification-preferences', '/family/invite-link'];
// Parent-scope only: a student-scope token gets 403 forbidden_scope.
const PARENT_ONLY_ROUTES = new Set(['/family/money', '/family/invite-link']);
const MONTH_ROUTES = ['/family/home', '/family/attendance', '/family/homework', '/family/classes', '/family/money'];

const examOf = (n: number): FamilyExamResultSummary => ({
  examId: `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`, title: `Exam ${n}`, subject: 'math', examDate: '2026-11-01', status: 'graded',
  score: '17.00', totalMarks: '20.00', percent: 85, submittedAt: new Date(Date.UTC(2026, 10, n)).toISOString(),
});
const QUESTION_ID = '00000000-0000-4000-8000-0000000000aa';
const EXAM_OWNER = new Map<string, string>(); // examId -> studentId (filled by the fixture)
const examSource: FamilyExamsSource = {
  list: (_t, f) => Promise.resolve([...EXAM_OWNER].filter(([, sid]) => sid === f.studentId).map(([id]) => examOf(Number(id.slice(-12))))),
  detail: (_t, f, id): Promise<FamilyExamDetail | null> =>
    Promise.resolve(EXAM_OWNER.get(id) === f.studentId ? { ...examOf(Number(id.slice(-12))), answers: [{ questionId: QUESTION_ID, number: 1, kind: 'numeric', answered: true, correct: true, marks: '2.00', maxMarks: '2.00', note: null }], gradedPaperUrls: [] } : null),
  latest: (_t, f) => {
    const mine = [...EXAM_OWNER].find(([, sid]) => sid === f.studentId);
    return Promise.resolve(mine ? examOf(Number(mine[0].slice(-12))) : null);
  },
};

describe('family scope and isolation matrix', () => {
  // Heavy fixtures + argon2 under `-w 3`: one case timed out once from load alone.
  jest.setTimeout(90_000);
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  const nowMs = Date.parse('2026-12-10T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: CLOCK, value: () => nowMs }, { token: FAMILY_EXAMS_SOURCE, value: examSource }] }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const one = async (token: string, c: ReturnType<typeof cmd>) => {
    expect((await postCommands(app, token, [c])).body.results[0]).toMatchObject({ status: 'applied' });
  };
  const insertRow = async (table: 'attendance' | 'homework', tenantId: string, userId: string, studentId: string, groupId: string, date: string, status: string) => {
    const id = randomUUID();
    await tdb.owner.query(`insert into ${table} (id, tenant_id, student_id, group_id, date, status, marked_by, notes) values ($1,$2,$3,$4,$5,$6,$7,'teacher note')`, [id, tenantId, studentId, groupId, date, status, userId]);
    return id;
  };

  async function fixture() {
    const t = await signupTeacher(app, 't@mail.com');
    const u = await signupTeacher(app, 'u@mail.com');
    const A = await seedBillableStudent(app, t.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    const groupId = A.groupId;
    const B = randomUUID();
    await one(t.accessToken, cmd('student.create', { id: B, cardCode: 'BBBBBBB2', name: 'Student', groupId, joinDate: '2025-01-01' }));
    const C = await seedBillableStudent(app, u.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    const familyId = randomUUID();
    await tdb.owner.query('update students set family_id = $1 where id = any($2)', [familyId, [A.studentId, B]]);
    await one(t.accessToken, cmd('profile.patch', { fields: { graceDays: 5 } }));

    const ids: string[] = [t.tenantId, A.studentId, groupId];
    const money = async (token: string, studentId: string) => {
      await one(token, cmd('invoice.create', { studentId, month: '2026-11' }));
      const p1 = cmd('payment.record', { studentId, month: '2026-11', amount: '370.00', method: 'cash' });
      await one(token, p1);
      const refund = cmd('credit.refund', { studentId, amount: '20.00', note: 'x' });
      await one(token, refund);
      await one(token, cmd('invoice.create', { studentId, month: '2026-12' }));
      // November's 50.00 over went to December by itself, so 50.00 of this is over again.
      const p2 = cmd('payment.record', { studentId, month: '2026-12', amount: '300.00', method: 'instapay' });
      await one(token, p2);
      const spent = await tdb.owner.query("select id from payment_events where student_id = $1 and kind = 'credit'", [studentId]);
      return [p1.commandId, refund.commandId, p2.commandId, ...spent.rows.map((r: { id: string }) => r.id)];
    };
    ids.push(...(await money(t.accessToken, A.studentId)));
    await money(t.accessToken, B);
    await money(u.accessToken, C.studentId);
    for (const m of ['2026-11', '2026-12']) ids.push((await invoiceOf(tdb, t.tenantId, A.studentId, m))!.id);
    const bInvoice = (await invoiceOf(tdb, t.tenantId, B, '2026-12'))!.id;
    for (const [d, s] of [['2026-12-02', 'present'], ['2026-12-03', 'absent']]) {
      ids.push(await insertRow('attendance', t.tenantId, t.userId, A.studentId, groupId, d, s));
      await insertRow('attendance', t.tenantId, t.userId, B, groupId, d, 'late');
      await insertRow('attendance', u.tenantId, u.userId, C.studentId, C.groupId, d, 'late');
    }
    ids.push(await insertRow('homework', t.tenantId, t.userId, A.studentId, groupId, '2026-12-02', 'done'));
    await insertRow('homework', t.tenantId, t.userId, B, groupId, '2026-12-02', 'not_done');
    await insertRow('homework', u.tenantId, u.userId, C.studentId, C.groupId, '2026-12-02', 'not_done');

    EXAM_OWNER.clear();
    const [aExam, bExam, cExam] = [1, 2, 3].map((n) => examOf(n).examId);
    EXAM_OWNER.set(aExam, A.studentId).set(bExam, B).set(cExam, C.studentId);
    ids.push(aExam, QUESTION_ID);
    // A's own notifications (payment hooks above) are part of A's world.
    ids.push(...(await tdb.owner.query("select id from notifications where student_id = $1", [A.studentId])).rows.map((r: { id: string }) => r.id));
    const aParent = await familyToken(app, t.accessToken, A.studentId, 'parent');
    const aStudent = await familyToken(app, t.accessToken, A.studentId, 'student');
    const bParent = await familyToken(app, t.accessToken, B, 'parent');
    const cParent = await familyToken(app, u.accessToken, C.studentId, 'parent');
    return { aExam, bExam, cExam, t, u, A: A.studentId, B, C: C.studentId, groupId, bInvoice, ids, aParent, aStudent, bParent, cParent };
  }

  it('parent home lastPayment is a payment, never the newer refund', async () => {
    const f = await fixture();
    await one(f.t.accessToken, cmd('credit.refund', { studentId: f.A, amount: '5.00', note: 'late' }));
    const home = await familyGet(app, f.aParent, '/family/home');
    const money = await familyGet(app, f.aParent, '/family/money');
    expect(money.body.payments[0].kind).toBe('refund'); // the refund is newest overall
    expect(home.body.money.lastPayment.kind).toBe('payment');
    expect(home.body.money.lastPayment.id).toBe(money.body.payments.find((p: { kind: string }) => p.kind === 'payment').id);
  });

  it('route list equals the controller GET routes', () => {
    const proto = FamilyController.prototype as unknown as Record<string, unknown>;
    const gets = Object.getOwnPropertyNames(proto).filter((n) => n !== 'constructor' && Reflect.getMetadata(METHOD_METADATA, proto[n] as object) === RequestMethod.GET);
    const paths = gets.map((n) => `/family/${Reflect.getMetadata(PATH_METADATA, proto[n] as object)}`);
    const reflected = paths.filter((p) => !p.includes(':'));
    expect([...reflected].sort()).toEqual([...FAMILY_GET_ROUTES].sort());
    expect(paths.filter((p) => p.includes(':'))).toEqual(['/family/exams/:examId']);
  });

  it('RF1: student scope never carries an amount; parent scope does', async () => {
    const f = await fixture();
    for (const route of FAMILY_GET_ROUTES) {
      const r = await familyGet(app, f.aStudent, route);
      expect([route, r.status]).toEqual([route, PARENT_ONLY_ROUTES.has(route) ? 403 : 200]);
      if (PARENT_ONLY_ROUTES.has(route)) expect(r.body.error.code).toBe('forbidden_scope');
      expect([route, amountLeaks(r.body, AMOUNT_KEYS, { rootIsExam: route === '/family/exams' })]).toEqual([route, []]);
    }
    for (const route of [`/family/exams/${f.aExam}`, '/family/home']) {
      const r = await familyGet(app, f.aStudent, route);
      expect(r.status).toBe(200);
      expect(amountLeaks(r.body, AMOUNT_KEYS, { rootIsExam: route.startsWith('/family/exams/') })).toEqual([]);
    }
    // The exams payload is really there (non-vacuous) and its marks are exempt.
    const list = await familyGet(app, f.aStudent, '/family/exams');
    expect(JSON.stringify(list.body)).toContain('17.00');
    expect((await familyGet(app, f.aStudent, '/family/home')).body.latestExam).toMatchObject({ score: '17.00' });
    for (const m of ['2026-11', '2026-12']) for (const route of ['/family/homework', '/family/attendance']) {
      const r = await familyGet(app, f.aStudent, `${route}?month=${m}`);
      expect(r.status).toBe(200);
      expect(amountLeaks(r.body, AMOUNT_KEYS)).toEqual([]);
    }
    for (const route of ['/family/home', '/family/money']) {
      const r = await familyGet(app, f.aParent, route);
      expect(r.status).toBe(200);
      expect(deepStrings(r.body)).toContain('50.00');
    }
  });

  it("RF3: A's tokens never see an id outside A's world; sibling/other-tenant rows are absent", async () => {
    const f = await fixture();
    const allowed = new Set(f.ids);
    for (const [who, token] of [['parent', f.aParent], ['student', f.aStudent]] as const) {
      const seen = new Set<string>();
      const routes = [...FAMILY_GET_ROUTES, `/family/exams/${f.aExam}`, '/family/attendance?month=2026-12', '/family/homework?month=2026-12'];
      for (const route of routes) {
        const r = await familyGet(app, token, route);
        const ok = who === 'student' && PARENT_ONLY_ROUTES.has(route) ? 403 : 200;
        expect(`${who} ${route} ${r.status} ${JSON.stringify(r.body).slice(0, 200)}`).toContain(` ${ok} `);
        for (const x of deepStrings(r.body)) if (UUID_RE.test(x)) seen.add(x);
        if (route === '/family/attendance') {
          expect(r.body.counts).toEqual({ present: 1, absent: 1 });
          expect(r.body.days.map((d: { status: string }) => d.status).sort()).toEqual(['absent', 'present']);
        }
        if (route === '/family/homework') expect(r.body.days.map((d: { status: string }) => d.status)).toEqual(['done']);
      }
      expect(`${who} ${[...seen].filter((x) => !allowed.has(x))}`).toBe(`${who} `);
      for (const bad of [f.B, f.C, f.u.tenantId, f.bInvoice, f.bExam, f.cExam]) expect(seen.has(bad)).toBe(false);
    }
  });

  it('401 matrix: no token, staff JWT, revoked, rotated and deleted-student devices are identical on every route', async () => {
    const f = await fixture();
    const http = () => request(app.getHttpServer());
    const bearer = (tk: string) => ({ Authorization: `Bearer ${tk}` });
    const t = f.t.accessToken;
    // Revoked: a second parent device of A, revoked by staff.
    const revoked = await familyToken(app, t, f.A, 'parent');
    const revokedId = (await tdb.owner.query("select d.id from family_devices d join access_codes c on c.id = d.access_code_id where c.student_id = $1 and c.scope = 'parent' and d.revoked_at is null", [f.A])).rows[0].id as string;
    expect((await http().delete(`/students/${f.A}/devices/${revokedId}`).set(bearer(t))).status).toBe(204);
    // Rotated: aStudent's code is rotated after it was redeemed.
    expect((await http().post(`/students/${f.A}/access-codes/student/rotate`).set(bearer(t))).status).toBe(201);
    // Deleted: B is deleted.
    expect((await postCommands(app, t, [cmd('entity.delete', { entity: 'student', id: f.B })])).body.results[0].status).toBe('applied');

    const routes = [...FAMILY_GET_ROUTES, `/family/exams/${f.aExam}`];
    const bodies = new Set<string>();
    const cases: [string, Record<string, string>][] = [
      ['none', {}],
      ['staff', bearer(t)],
      ['revoked', { Authorization: `Family ${revoked}` }],
      ['rotated', { Authorization: `Family ${f.aStudent}` }],
      ['deleted', { Authorization: `Family ${f.bParent}` }],
    ];
    for (const route of routes) {
      // The per-IP bad-token limiter (30/min) is its own feature; reset it so the matrix measures auth, not throttling.
      const bad = await redis.keys(`${prefix}:family:badtoken:*`);
      if (bad.length) await redis.del(...bad);
      for (const [name, headers] of cases) {
        const r = await http().get(route).set(headers);
        expect(`${name} ${route} ${r.status}`).toBe(`${name} ${route} 401`);
        bodies.add(r.text);
      }
    }
    expect(bodies.size).toBe(1);
  });

  it('another tenant\'s token never reads this tenant\'s data on any route', async () => {
    const f = await fixture();
    const mine = new Set([...f.ids, f.B, f.bInvoice, f.bExam].filter((x) => x !== f.u.tenantId));
    for (const route of [...FAMILY_GET_ROUTES, `/family/exams/${f.aExam}`, `/family/exams/${f.bExam}`]) {
      const r = await familyGet(app, f.cParent, route);
      if (route.startsWith('/family/exams/')) {
        expect(r.status).toBe(404);
        continue;
      }
      expect(r.status).toBe(200);
      expect(deepStrings(r.body).filter((x) => mine.has(x))).toEqual([]);
    }
  });

  it('amountLeaks: amount keys are caught even under exams; only mark fields there are exempt', () => {
    expect(amountLeaks({ exams: [{ score: '17.00', totalMarks: '20.00', percent: 85, answers: [{ marks: '2.00' }] }] }, AMOUNT_KEYS)).toEqual([]);
    expect(amountLeaks({ exams: [{ score: '17.00', fee: 5 }] }, AMOUNT_KEYS)).toEqual(['exams.0.fee']);
    expect(amountLeaks({ exams: [{ title: '12.00' }] }, AMOUNT_KEYS)).toEqual(['exams.0.title=12.00']);
    expect(amountLeaks({ score: '1.00', fee: '3.00' }, AMOUNT_KEYS, { rootIsExam: true })).toEqual(['fee', 'fee=3.00']);
    expect(amountLeaks({ money: { score: '1.00' } }, AMOUNT_KEYS)).toEqual(['money.score=1.00']);
    expect(amountLeaks({ money: { items: [{ score: '1.00' }] } }, AMOUNT_KEYS)).toEqual(['money.items.0.score=1.00']);
    expect(amountLeaks({ latestExam: { score: '1.00' } }, AMOUNT_KEYS)).toEqual([]);
    expect(amountLeaks({ items: [{ score: '1.00' }] }, AMOUNT_KEYS)).toEqual(['items.0.score=1.00']);
  });

  it('RF3: foreign exam ids and random ids give byte-identical 404s', async () => {
    const f = await fixture();
    const bodies: string[] = [];
    for (const id of [f.bInvoice, f.bExam, f.cExam, f.C, randomUUID(), 'not-a-uuid']) {
      const r = await familyGet(app, f.aParent, `/family/exams/${id}`);
      expect(r.status).toBe(404);
      bodies.push(r.text);
    }
    expect(new Set(bodies).size).toBe(1);
  });

  it('RF3: query tricks are 400 validation_failed on every route', async () => {
    const f = await fixture();
    for (const route of FAMILY_GET_ROUTES) {
      for (const q of [`studentId=${f.B}`, `tenantId=${f.u.tenantId}`]) {
        const r = await familyGet(app, f.aParent, `${route}?${q}`);
        expect(`${route}?${q} ${r.status} ${r.body?.error?.code}`).toBe(`${route}?${q} 400 validation_failed`);
      }
    }
    for (const route of MONTH_ROUTES) {
      expect((await familyGet(app, f.aParent, `${route}?month=2026-12&studentId=${f.B}`)).status).toBe(400);
    }
    expect((await familyGet(app, f.aParent, `/family/exams/${randomUUID()}?studentId=${f.B}`)).status).toBe(400);
  });

  it('ETags: equal for same teacher content, differ by scope on attendance, cross-tenant etag gives 200', async () => {
    const f = await fixture();
    const teacher = async (tok: string) => (await familyGet(app, tok, '/family/teacher')).headers.etag;
    expect(await teacher(f.aParent)).toBe(await teacher(f.bParent));
    const ap = await familyGet(app, f.aParent, '/family/attendance');
    const as = await familyGet(app, f.aStudent, '/family/attendance', { 'If-None-Match': ap.headers.etag });
    expect(as.status).toBe(200);
    expect(as.headers.etag).not.toBe(ap.headers.etag);
    const home = await familyGet(app, f.aParent, '/family/home');
    const c = await familyGet(app, f.cParent, '/family/home', { 'If-None-Match': home.headers.etag });
    expect(c.status).toBe(200);
    expect(c.headers.etag).not.toBe(home.headers.etag);
  });

  it('bad or staff credentials get 401 and leave the per-device counter untouched', async () => {
    const f = await fixture();
    const http = () => request(app.getHttpServer());
    const before = (await redis.keys(`${prefix}:family:dev:*`)).length;
    expect((await http().get('/family/me')).status).toBe(401);
    expect((await http().get('/family/me').set({ Authorization: 'Family nope' })).status).toBe(401);
    expect((await http().get('/family/me').set({ Authorization: `Bearer ${f.t.accessToken}` })).status).toBe(401);
    expect((await http().get('/family/home').set({ Authorization: `Bearer ${f.t.accessToken}` })).status).toBe(401);
    expect((await redis.keys(`${prefix}:family:dev:*`)).length).toBe(before);
    expect((await familyGet(app, f.aParent, '/family/me')).status).toBe(200);
    expect((await redis.keys(`${prefix}:family:dev:*`)).length).toBe(before + 1);
  });
});
