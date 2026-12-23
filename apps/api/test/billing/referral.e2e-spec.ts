import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { ReferralService } from '../../src/billing/referral.service';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

describe('referrals', () => {
  let db: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    db = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(db, { env: { BILLING_GATEWAY: 'fake', PUBLIC_BASE_URL: 'https://mudarris.test' } }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await db?.destroy();
  }, 120_000);
  // The cases sign up more teachers from one IP than the signup throttle allows in a window: reset it per case.
  beforeEach(async () => {
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const signup = (email: string, ref?: string) =>
    request(app.getHttpServer()).post('/auth/signup').send({ email, password: 'password123', displayName: 'Owner', teacherName: 'Teacher', acceptTerms: true, ref });

  it('GET /join: a valid code redirects with ref, an unknown one without, both 302', async () => {
    const a = await signup(`r-${randomUUID()}@x.com`).expect(201);
    const { rows } = await db.owner.query('select referral_code from tenants where id = $1', [a.body.tenant.id]);
    const code: string = rows[0].referral_code;
    const ok = await request(app.getHttpServer()).get('/join').query({ ref: code.toLowerCase() }).expect(302);
    expect(ok.headers.location).toBe(`https://mudarris.test/signup?ref=${code}`);
    const bad = await request(app.getHttpServer()).get('/join').query({ ref: 'T-ZZZZ' }).expect(302);
    expect(bad.headers.location).toBe('https://mudarris.test/signup');
  });

  it('signup attributes once; an unknown ref still signs up with null attribution', async () => {
    const a = await signup(`r-${randomUUID()}@x.com`).expect(201);
    const { rows } = await db.owner.query('select referral_code from tenants where id = $1', [a.body.tenant.id]);
    const b = await signup(`b-${randomUUID()}@x.com`, rows[0].referral_code.toLowerCase()).expect(201);
    const c = await signup(`c-${randomUUID()}@x.com`, 'T-NOPE').expect(201);
    const t = await db.owner.query('select id, referred_by_tenant_id, referral_source, signup_ref from tenants where id = any($1)', [[b.body.tenant.id, c.body.tenant.id]]);
    const rb = t.rows.find((r) => r.id === b.body.tenant.id);
    const rc = t.rows.find((r) => r.id === c.body.tenant.id);
    expect(rb).toMatchObject({ referred_by_tenant_id: a.body.tenant.id, referral_source: 'teacher' });
    expect(rc).toMatchObject({ referred_by_tenant_id: null, referral_source: null, signup_ref: 'T-NOPE' });
  });

  it('first success of the referred teacher grants both a month; the second payment grants nothing', async () => {
    const a = await signup(`r-${randomUUID()}@x.com`).expect(201);
    const { rows } = await db.owner.query('select referral_code from tenants where id = $1', [a.body.tenant.id]);
    const b = await signup(`b-${randomUUID()}@x.com`, rows[0].referral_code).expect(201);
    const sub = await db.owner.query('select id from subscriptions where tenant_id = $1', [b.body.tenant.id]);
    const pay = async (paidAt: string) => {
      const id = randomUUID();
      await db.owner.query(
        `insert into billing_payments(id, tenant_id, subscription_id, kind, plan_code, interval, amount_egp, status, paid_at) values ($1,$2,$3,'initial','basic','month','199.00','success',$4)`,
        [id, b.body.tenant.id, sub.rows[0].id, paidAt],
      );
      return id;
    };
    const referral = app.get(ReferralService);
    await referral.onFirstPayment(await pay('2027-01-01T00:00:00Z'));
    await referral.onFirstPayment(await pay('2027-02-01T00:00:00Z'));
    const rw = await db.owner.query('select status, months from referral_rewards where referred_tenant_id = $1', [b.body.tenant.id]);
    expect(rw.rows).toEqual([{ status: 'granted', months: 1 }]);
    const ref = await db.owner.query('select credit_months from subscriptions where tenant_id = $1', [a.body.tenant.id]);
    expect(ref.rows[0].credit_months).toBe(1); // referrer is in trial: banked credit
  });
});
