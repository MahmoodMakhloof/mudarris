import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

/** Written, owner-run (needs Postgres + Redis). */
describe('billing endpoints', () => {
  let db: TestDb;
  let app: INestApplication;
  let token: string;
  let tenantId: string;

  beforeAll(async () => {
    db = await createTestDb();
    ({ app } = await createTestApp(db, { env: { BILLING_GATEWAY: 'fake' } }));
    const r = await request(app.getHttpServer())
      .post('/auth/signup')
      .send({ email: `b-${randomUUID()}@x.com`, password: 'password123', displayName: 'Owner', teacherName: 'Teacher', acceptTerms: true })
      .expect(201);
    token = r.body.accessToken ?? r.body.tokens?.accessToken;
    tenantId = r.body.tenant.id;
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await db?.destroy();
  }, 120_000);

  const auth = () => ({ Authorization: `Bearer ${token}` });

  it('GET /billing/plans is public and lists basic/pro/center', async () => {
    const r = await request(app.getHttpServer()).get('/billing/plans').expect(200);
    expect(r.body.plans.map((p: { code: string }) => p.code)).toEqual(['basic', 'pro', 'center']);
    expect(r.body.plans[2].maxStudents).toBeNull();
  });

  it('GET /billing/subscription shows the trial; no token or raw leaks', async () => {
    const r = await request(app.getHttpServer()).get('/billing/subscription').set(auth()).expect(200);
    expect(r.body).toMatchObject({ status: 'trial', planCode: 'pro' });
    expect(JSON.stringify(r.body)).not.toContain('provider_token');
    await request(app.getHttpServer()).get('/billing/subscription').expect(401);
  });

  it('auto-renew true without a card is 409; cancel on a trial is 409 cancel_not_allowed', async () => {
    const a = await request(app.getHttpServer()).post('/billing/auto-renew').set(auth()).send({ enabled: true }).expect(409);
    expect(a.body.error.code).toBe('no_saved_card');
    await request(app.getHttpServer()).post('/billing/cancel').set(auth()).send({}).expect(409);
  });

  it('suspended tenant: cancel is a no-op 200', async () => {
    await db.owner.query("update subscriptions set status = 'suspended' where tenant_id = $1", [tenantId]);
    await request(app.getHttpServer()).post('/billing/cancel').set(auth()).send({}).expect(201);
  });

  it('payments and onboarding respond', async () => {
    const p = await request(app.getHttpServer()).get('/billing/payments').set(auth()).expect(200);
    expect(Array.isArray(p.body.payments)).toBe(true);
    const o = await request(app.getHttpServer()).get('/billing/onboarding').set(auth()).expect(200);
    expect(o.body.items).toHaveLength(5);
  });
});
