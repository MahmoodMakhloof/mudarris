import { randomUUID } from 'node:crypto';
import { PATH_METADATA, METHOD_METADATA } from '@nestjs/common/constants';
import { RequestMethod, INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { FamilyController } from '../../src/family/family.controller';
import { AMOUNT_KEYS } from '../../src/family/views/money.student';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys, deepStrings, familyGet, familyToken } from '../support/family';
import { invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const MONEY_RE = /^-?\d{1,10}\.\d{2}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const FAMILY_GET_ROUTES = ['/family/me', '/family/home', '/family/teacher', '/family/student', '/family/attendance', '/family/homework', '/family/money', '/family/exams'];
const MONTH_ROUTES = ['/family/home', '/family/attendance', '/family/homework', '/family/money'];

describe('family scope and isolation matrix', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  const nowMs = Date.parse('2026-12-10T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: CLOCK, value: () => nowMs }] }));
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
      const p2 = cmd('payment.record', { studentId, month: '2026-12', amount: '100.00', method: 'instapay' });
      await one(token, p2);
      return [p1.commandId, refund.commandId, p2.commandId];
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

    const aParent = await familyToken(app, t.accessToken, A.studentId, 'parent');
    const aStudent = await familyToken(app, t.accessToken, A.studentId, 'student');
    const bParent = await familyToken(app, t.accessToken, B, 'parent');
    const cParent = await familyToken(app, u.accessToken, C.studentId, 'parent');
    return { t, u, A: A.studentId, B, C: C.studentId, groupId, bInvoice, ids, aParent, aStudent, bParent, cParent };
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
      expect(r.status).toBe(route === '/family/money' ? 403 : 200);
      if (route === '/family/money') expect(r.body.error.code).toBe('forbidden_scope');
      expect(deepKeys(r.body).filter((k) => (AMOUNT_KEYS as readonly string[]).includes(k))).toEqual([]);
      expect(deepStrings(r.body).filter((v) => MONEY_RE.test(v))).toEqual([]);
    }
    for (const route of ['/family/home', '/family/money']) {
      const r = await familyGet(app, f.aParent, route);
      expect(r.status).toBe(200);
      expect(deepStrings(r.body)).toContain('50.00');
    }
  });

  it("RF3: A-parent never sees an id outside A's world; sibling/other-tenant rows are absent", async () => {
    const f = await fixture();
    const allowed = new Set(f.ids);
    const seen = new Set<string>();
    for (const route of [...FAMILY_GET_ROUTES, '/family/attendance?month=2026-11']) {
      const r = await familyGet(app, f.aParent, route);
      expect(`${route} ${r.status} ${JSON.stringify(r.body).slice(0, 200)}`).toMatch(/ 200 /);
      for (const s of deepStrings(r.body)) if (UUID_RE.test(s)) seen.add(s);
      if (route === '/family/attendance') {
        expect(r.body.counts).toEqual({ present: 1, absent: 1 });
        expect(r.body.days.map((d: { status: string }) => d.status).sort()).toEqual(['absent', 'present']);
      }
      if (route === '/family/homework') expect(r.body.days.map((d: { status: string }) => d.status)).toEqual(['done']);
    }
    expect([...seen].filter((s) => !allowed.has(s))).toEqual([]);
    for (const bad of [f.B, f.C, f.u.tenantId, f.bInvoice]) expect(seen.has(bad)).toBe(false);
  });

  it('RF3: foreign exam ids and random ids give byte-identical 404s', async () => {
    const f = await fixture();
    const bodies: string[] = [];
    for (const id of [f.bInvoice, f.C, randomUUID(), 'not-a-uuid']) {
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
