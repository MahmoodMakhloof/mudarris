import { randomBytes, randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { ErasedFilesJob } from '../../src/privacy/erased-files.job';
import { MemoryObjectStore } from '../../src/storage/memory-object-store';
import { OBJECT_STORE } from '../../src/storage/object-store';
import { TenantStorage } from '../../src/storage/tenant-storage';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, feedAll, seedExam, seedQuestions } from '../support/exams';
import { familyGet, familyToken } from '../support/family';
import { currentCairoMonth } from '../support/money';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const HOUR = 3_600_000;
/** Words that belong to one student and appear nowhere else. */
const OMAR = { name: 'عمر طارق زهران', phone: '01012345678', parentName: 'طارق زهران', parentPhone: '01112345678', notes: 'بيتعب بسرعة' };
const ADAM = { name: 'آدم سامي وهبة', phone: '01099999999', parentName: 'سامي وهبة', parentPhone: '01199999999', notes: 'بيقعد قدام' };

/** Erasing what is kept about a student or a teacher (migration 0044, student.erase). */
describe('erasing', () => {
  let tdb: TestDb;
  let app: INestApplication;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, { trustProxy: 1 }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(() => tdb.truncate());

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const store = () => app.get<MemoryObjectStore>(OBJECT_STORE);
  let ip = 0;
  /** Sign-ups are counted by address. */
  const signup = (email: string) => signupTeacher(app, email, { 'X-Forwarded-For': `10.91.0.${++ip}` });
  const applied = async (token: string, type: string, payload: object) => {
    const r = (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
    expect({ type, r }).toMatchObject({ r: { status: 'applied' } });
    return r;
  };
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];

  async function admin(): Promise<string> {
    const [id, sid] = [randomUUID(), randomUUID()];
    await tdb.owner.query("insert into platform_admins(id, email, password_hash, totp_secret_enc) values ($1, $2, 'x', '\\x00')", [id, `${id}@admin.test`]);
    await tdb.owner.query(
      "insert into platform_admin_sessions(id, admin_id, token_hash, absolute_expires_at) values ($1, $2, $3, now() + interval '12 hours')",
      [sid, id, randomBytes(32)],
    );
    return sign({ sub: id, sid, typ: 'admin' }, loadEnv().ADMIN_JWT_SECRET, { algorithm: 'HS256', expiresIn: 600 });
  }

  /** Every table and how many of its rows say `word` anywhere. */
  async function whereSaid(word: string): Promise<Record<string, number>> {
    const { rows: tables } = await tdb.owner.query<{ t: string }>("select tablename as t from pg_tables where schemaname = 'public' order by 1");
    const out: Record<string, number> = {};
    for (const { t } of tables) {
      const { rows } = await tdb.owner.query<{ n: number }>(`select count(*)::int as n from public.${t} x where strpos(x::text, $1) > 0`, [word]);
      if (rows[0].n > 0) out[t] = rows[0].n;
    }
    return out;
  }

  /** A teacher with two students, and everything a term leaves behind about the first. */
  async function term(email: string, person: typeof OMAR = OMAR) {
    const t = await signup(email);
    const [group, omar, sara] = [randomUUID(), randomUUID(), randomUUID()];
    const month = currentCairoMonth();
    await applied(t.accessToken, 'group.create', { id: group, name: 'سبت 5', subject: 'رياضيات', stage: 'secondary', gradeYear: '3rd_secondary', pricePerMonth: '200.00' });
    for (const [id, card, s] of [
      [omar, 'ABCD2345', person],
      [sara, 'SARA2345'.replace('S', '5'), { name: 'سارة محمود', phone: '01212345678', parentPhone: '01512345678' }],
    ] as const) {
      await applied(t.accessToken, 'student.create', { id, cardCode: card, groupId: group, joinDate: `${currentCairoMonth(-3)}-01`, ...s });
      await applied(t.accessToken, 'attendance.mark', { studentId: id, groupId: group, date: `${month}-01`, status: 'late', notes: `ملاحظة ${id}` });
      await applied(t.accessToken, 'homework.mark', { studentId: id, groupId: group, date: `${month}-01`, status: 'not_done', notes: `ملاحظة ${id}` });
      await applied(t.accessToken, 'payment.record', { studentId: id, month, amount: '150.00', method: 'cash', note: `من ${s.name}` });
      await applied(t.accessToken, 'invoice.adjust', { studentId: id, month, delta: '-10.00', reason: `عشان ${s.name}` });
    }
    const [q] = await seedQuestions(app, t.accessToken, [essaySpec()]);
    const exam = await seedExam(app, t.accessToken, { groupId: group, questions: [q], status: 'finished' });
    const photo = randomUUID();
    for (const id of [omar, sara]) {
      await applied(t.accessToken, 'exam_result.submit', {
        examId: exam, studentId: id, attempt: 0, revision: 1, status: 'submitted', startedAt: '2026-12-01T10:00:00.000Z',
        answers: [{ questionId: examQuestionId(exam, q), textAnswer: `إجابة ${id}`, photoIds: [photo] }],
      });
      await applied(t.accessToken, 'essay.grade', { examId: exam, studentId: id, questionId: examQuestionId(exam, q), marks: '1.00', feedback: `كويس ${id}` });
      await store().put(app.get(TenantStorage).answerPhotoKey(t.tenantId, exam, id, photo), Buffer.from('jpeg'), 'image/jpeg');
    }
    const device = await familyToken(app, t.accessToken, omar, 'parent');
    await http().post(`/students/${omar}/consent`).set(bearer(t.accessToken)).send({ decision: 'given', guardianName: person.parentName });
    return { ...t, group, omar, sara, exam, photo, month, device };
  }

  describe('a student', () => {
    it('is gone from every table but the money, where he has no name; nobody else is touched', async () => {
      const t = await term('a@mail.com');
      const other = await term('b@mail.com', ADAM);
      for (const w of Object.values(OMAR)) expect(Object.keys(await whereSaid(w))).toContain('students');
      const sara = await whereSaid(t.sara);
      const others = await whereSaid(other.omar);
      const paid = await tdb.owner.query('select sum(amount) as paid from payment_events where tenant_id = $1', [t.tenantId]);
      const { next } = await feedAll(app, t.accessToken);

      expect(await one(t.accessToken, 'student.erase', { id: t.omar })).toMatchObject({ status: 'applied', entityId: t.omar });

      for (const w of Object.values(OMAR)) expect(await whereSaid(w)).toEqual({});
      // His number in the books, the invoice and payment that hang on it, and that he was erased.
      expect(Object.keys(await whereSaid(t.omar)).sort()).toEqual([
        'audit_log', 'erasures', 'invoice_adjustments', 'invoices', 'payment_events', 'students', 'sync_changes', 'sync_commands',
      ]);
      const audit = await tdb.owner.query("select action, data from audit_log where tenant_id = $1 and (entity_id = $2 or strpos(data::text, $2::text) > 0)", [t.tenantId, t.omar]);
      expect(audit.rows.every((r) => JSON.stringify(r.data) === '{}')).toBe(true);
      expect(audit.rows.map((r) => r.action)).toContain('student.erased');
      expect((await tdb.owner.query('select sum(amount) as paid from payment_events where tenant_id = $1', [t.tenantId])).rows).toEqual(paid.rows);
      expect((await tdb.owner.query('select count(*)::int as n from payment_events where student_id = $1 and note is not null', [t.omar])).rows[0].n).toBe(0);

      // The other student and the other teacher have exactly what they had.
      expect(await whereSaid(t.sara)).toEqual(sara);
      expect(await whereSaid(other.omar)).toEqual(others);
      expect((await tdb.owner.query('select count(*)::int as n from payment_events where student_id = $1 and note is not null', [t.sara])).rows[0].n).toBe(1);

      // The parent's phone is signed out, and the teacher's phones learn it like any other change.
      expect((await familyGet(app, t.device, '/family/me')).status).toBe(401);
      const r = await http().get('/sync/changes').query({ after: next, limit: 500 }).set(bearer(t.accessToken));
      const changes = r.body.changes as { entity: string; id: string; op: string; data: Record<string, unknown> | null }[];
      const student = changes.find((c) => c.entity === 'students');
      expect(student?.data).toMatchObject({ id: t.omar, phone: null, parentName: null, parentPhone: null, notes: null, deletedAt: expect.any(String) });
      expect(student?.data?.cardCode).not.toBe('ABCD2345');
      expect(changes.filter((c) => c.op === 'delete').map((c) => c.entity).sort()).toEqual(['attendance', 'exam_results', 'homework']);
      expect(changes.find((c) => c.entity === 'exam_results')?.id).toBe(examResultId(t.exam, t.omar));
    });

    it('works on a student deleted before, once is enough, and an unknown or foreign id is not found', async () => {
      const t = await term('a@mail.com');
      const b = await signup('b@mail.com');
      await applied(t.accessToken, 'entity.delete', { entity: 'student', id: t.omar });
      expect(await one(b.accessToken, 'student.erase', { id: t.omar })).toMatchObject({ status: 'rejected', code: 'not_found' });
      expect(await whereSaid(OMAR.name)).not.toEqual({});
      await applied(t.accessToken, 'student.erase', { id: t.omar });
      await applied(t.accessToken, 'student.erase', { id: t.omar });
      expect(await whereSaid(OMAR.name)).toEqual({});
      expect((await tdb.owner.query('select student_id from erasures')).rows).toEqual([{ student_id: t.omar }]);
      expect(await one(t.accessToken, 'student.erase', { id: randomUUID() })).toMatchObject({ status: 'rejected', code: 'not_found' });
      expect(await one(t.accessToken, 'student.erase', { id: t.sara, extra: 1 })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    });

    it('only the owner may: an assistant who can delete students cannot', async () => {
      const t = await term('a@mail.com');
      const staff = await staffSession(app, t.accessToken, { email: 's@mail.com', role: 'supervisor' });
      expect(await one(staff, 'student.erase', { id: t.omar })).toMatchObject({ status: 'rejected', code: 'forbidden' });
      expect(await one(staff, 'entity.delete', { entity: 'student', id: t.omar })).toMatchObject({ status: 'applied' });
    });

    it('his photos follow once every upload link has run out, and only his', async () => {
      const t = await term('a@mail.com');
      const storage = app.get(TenantStorage);
      const job = app.get(ErasedFilesJob);
      const his = storage.answerPhotoKey(t.tenantId, t.exam, t.omar, t.photo);
      const hers = storage.answerPhotoKey(t.tenantId, t.exam, t.sara, t.photo);
      await applied(t.accessToken, 'student.erase', { id: t.omar });
      expect(await job.runOnce(new Date())).toEqual({ erasures: 0, files: 0 });
      expect(await store().head(his)).not.toBeNull();
      expect(await job.runOnce(new Date(Date.now() + HOUR))).toEqual({ erasures: 1, files: 1 });
      expect(await store().head(his)).toBeNull();
      expect(await store().head(hers)).not.toBeNull();
      expect(await job.runOnce(new Date(Date.now() + 2 * HOUR))).toEqual({ erasures: 0, files: 0 });
    });
  });

  describe('a teacher', () => {
    /** What the platform keeps about somebody it was paid by. */
    const KEPT = ['subscriptions', 'billing_payments', 'billing_events'];

    it('erase_tenant names every table that has a tenant_id, or it is on the short list of what stays', async () => {
      const { rows } = await tdb.owner.query<{ t: string }>(
        "select table_name as t from information_schema.columns where table_schema = 'public' and column_name = 'tenant_id' order by 1",
      );
      const { rows: src } = await tdb.owner.query<{ def: string }>("select pg_get_functiondef('erase_tenant(uuid)'::regprocedure) as def");
      const missing = rows.map((r) => r.t).filter((t) => !KEPT.includes(t) && !src[0].def.includes(`'${t}'`) && !src[0].def.includes(`public.${t} `));
      expect(missing).toEqual([]);
    });

    it('is gone with everything he kept, his login and his page; another teacher has what he had', async () => {
      const a = await term('a@mail.com');
      const b = await term('b@mail.com', ADAM);
      await staffSession(app, a.accessToken, { email: 'his@mail.com', role: 'assistant' });
      await staffSession(app, b.accessToken, { email: 'hers@mail.com', role: 'assistant' });
      await tdb.owner.query("update tenants set slug = 'mr-a' where id = $1", [a.tenantId]);
      await tdb.owner.query("insert into tenant_slug_history (old_slug, owner_tenant_id) values ('mr-old', $1)", [a.tenantId]);
      await tdb.owner.query(
        `insert into billing_payments (id, tenant_id, subscription_id, kind, plan_code, interval, amount_egp, status, raw, paid_at)
         select gen_random_uuid(), tenant_id, id, 'initial', plan_code, 'month', 199, 'success', '{"billing_data":{"phone":"01000000000"}}', now()
         from subscriptions where tenant_id = $1`,
        [a.tenantId],
      );
      await tdb.owner.query(
        "insert into billing_events (id, tenant_id, type, payload) values (gen_random_uuid(), $1, 'webhook', '{\"billing_data\":{\"phone\":\"01000000000\"}}')",
        [a.tenantId],
      );
      expect((await http().post('/auth/login').send({ email: 'a@mail.com', password: 'not-this' })).status).toBe(401);
      expect((await http().post('/auth/login').send({ email: 'hers@mail.com', password: 'not-this' })).status).toBe(401);
      const others = await whereSaid(b.tenantId);

      expect((await tdb.app.query('select erase_tenant($1)', [a.tenantId]).catch((e: { code: string }) => e)) as { code: string }).toMatchObject({ code: '42501' });
      expect((await tdb.owner.query('select erase_tenant($1) as done', [a.tenantId])).rows).toEqual([{ done: true }]);

      expect(Object.keys(await whereSaid(a.tenantId)).sort()).toEqual(['audit_log', 'billing_events', 'billing_payments', 'erasures', 'subscriptions', 'tenants']);
      for (const w of [...Object.values(OMAR), 'a@mail.com', 'his@mail.com', 'mr-a', 'mr-old', '01000000000']) {
        const said = await whereSaid(w);
        expect({ w, said }).toEqual({ w, said: {} });
      }
      expect(await whereSaid('hers@mail.com')).toEqual({ audit_log: 2, staff_users: 1 });
      expect((await tdb.owner.query('select amount_egp, status, raw from billing_payments')).rows).toEqual([{ amount_egp: '199.00', status: 'success', raw: null }]);
      expect((await tdb.owner.query("select action, tenant_id, data from audit_log where entity_id = $1", [a.tenantId])).rows).toEqual([
        { action: 'tenant.erased', tenant_id: null, data: {} },
      ]);
      expect((await tdb.owner.query('select email from staff_users order by email')).rows).toEqual([{ email: 'b@mail.com' }, { email: 'hers@mail.com' }]);
      expect(await whereSaid(b.tenantId)).toEqual(others);

      // His token means nothing any more, his address can be used again, and he may start over with the same e-mail.
      expect((await http().get('/students').set(bearer(a.accessToken))).status).toBe(401);
      expect((await http().post('/auth/login').send({ email: 'a@mail.com', password: 'secret123' })).status).toBe(401);
      expect((await signup('a@mail.com')).tenantId).not.toBe(a.tenantId);

      const job = app.get(ErasedFilesJob);
      const theirs = app.get(TenantStorage).answerPhotoKey(b.tenantId, b.exam, b.omar, b.photo);
      expect(await job.runOnce(new Date(Date.now() + HOUR))).toEqual({ erasures: 1, files: 2 });
      expect(await store().head(theirs)).not.toBeNull();
      expect((await tdb.owner.query('select erase_tenant($1) as done', [randomUUID()])).rows).toEqual([{ done: false }]);
    });

    it('asks in the app with his password, may change his mind, and only he may', async () => {
      const a = await signup('a@mail.com');
      const staff = await staffSession(app, a.accessToken, { email: 's@mail.com', role: 'supervisor' });
      const ask = (token: string, password: string) => http().post('/account/erasure').set(bearer(token)).send({ password });
      expect((await http().get('/account/erasure').set(bearer(a.accessToken))).body).toEqual({ requestedAt: null });
      expect((await ask(staff, 'newsecret123')).status).toBe(403);
      expect((await ask(a.accessToken, 'wrong-one')).body.error.code).toBe('wrong_password');
      const r = await ask(a.accessToken, 'secret123');
      expect(r.status).toBe(200);
      expect(r.body).toEqual({ requestedAt: expect.any(String) });
      expect((await ask(a.accessToken, 'secret123')).body).toEqual(r.body);
      expect((await http().get('/admin/erasures').set(bearer(await admin()))).body).toEqual({
        items: [{ tenantId: a.tenantId, displayName: 'Teacher', ownerEmail: 'a@mail.com', requestedAt: r.body.requestedAt }],
      });
      expect((await http().get('/admin/erasures').set(bearer(a.accessToken))).status).toBe(401);
      expect((await http().delete('/account/erasure').set(bearer(staff))).status).toBe(403);
      await http().delete('/account/erasure').set(bearer(a.accessToken)).expect(204);
      await http().delete('/account/erasure').set(bearer(a.accessToken)).expect(204);
      expect((await http().get('/account/erasure').set(bearer(a.accessToken))).body).toEqual({ requestedAt: null });
      expect((await http().get('/admin/erasures').set(bearer(await admin()))).body).toEqual({ items: [] });
      const audit = await tdb.owner.query("select action from audit_log where tenant_id = $1 and action like 'account.%' order by at", [a.tenantId]);
      expect(audit.rows.map((x) => x.action)).toEqual(['account.erasure_requested', 'account.erasure_withdrawn']);
    });
  });

  it('a backup put back brings nobody back: the list of the database it replaced erases them again', async () => {
    const a = await term('a@mail.com');
    const b = await term('b@mail.com', ADAM);
    // What the script reads before it restores: b as a whole, a student of his (gone with him), one of a, and one nobody knows.
    const list = [
      { tenant: a.tenantId, student: a.omar },
      { tenant: b.tenantId, student: b.sara },
      { tenant: b.tenantId, student: null },
      { tenant: a.tenantId, student: randomUUID() },
    ];
    // An erasure the backup already knew: its files came back with the photos.
    await applied(a.accessToken, 'student.erase', { id: a.sara });
    await app.get(ErasedFilesJob).runOnce(new Date(Date.now() + HOUR));
    const again = () => tdb.owner.query('select erase_again($1::jsonb) as n', [JSON.stringify(list)]);
    expect((await again()).rows).toEqual([{ n: 2 }]);
    expect(await whereSaid(OMAR.name)).toEqual({});
    expect(await whereSaid('b@mail.com')).toEqual({});
    expect((await again()).rows).toEqual([{ n: 0 }]);
    expect((await tdb.owner.query('select count(*)::int as n from erasures where files_erased_at is null')).rows).toEqual([{ n: 3 }]);
    expect((await tdb.owner.query('select erase_again(null) as n')).rows).toEqual([{ n: 0 }]);
  });
});
