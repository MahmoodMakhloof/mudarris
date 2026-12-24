import { randomBytes, randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { signupTeacher } from '../support/sync';

/** «كلّمنا» (0045): one number and one mail, public to read, the admin's to change. */
describe('how to reach the people who run the platform', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let admin: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb));
    const [id, sid] = [randomUUID(), randomUUID()];
    await tdb.owner.query("insert into platform_admins(id, email, password_hash, totp_secret_enc) values ($1, 'boss@admin.test', 'x', '\\x00')", [id]);
    await tdb.owner.query("insert into platform_admin_sessions(id, admin_id, token_hash, absolute_expires_at) values ($1, $2, $3, now() + interval '12 hours')", [
      sid,
      id,
      randomBytes(32),
    ]);
    admin = sign({ sub: id, sid, typ: 'admin' }, loadEnv().ADMIN_JWT_SECRET, { algorithm: 'HS256', expiresIn: 600 });
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);

  const http = () => request(app.getHttpServer());
  const shown = async () => (await http().get('/public/contact').expect(200)).body as { whatsapp: string | null; email: string };
  const save = (body: object, token = admin) => http().put('/admin/contact').set('Authorization', `Bearer ${token}`).send(body);
  const changes = async () => (await tdb.owner.query("select data, actor_id from audit_log where action = 'admin.contact_changed' order by at")).rows;

  it('starts with the mail alone', async () => {
    expect(await shown()).toEqual({ whatsapp: null, email: 'hello@mudarris.online' });
  });

  it('the number is typed as people write it and shown as WhatsApp takes it; the change says who made it', async () => {
    expect((await save({ whatsapp: '010 1234 5678', email: 'Help@Mudarris.online ' }).expect(200)).body).toEqual({ whatsapp: '201012345678', email: 'help@mudarris.online' });
    expect(await shown()).toEqual({ whatsapp: '201012345678', email: 'help@mudarris.online' });
    expect(await changes()).toEqual([{ data: { whatsapp: '201012345678', email: 'help@mudarris.online' }, actor_id: expect.any(String) }]);
    // The same again changes nothing, so it says nothing.
    await save({ whatsapp: '+201012345678', email: 'help@mudarris.online' }).expect(200);
    expect(await changes()).toHaveLength(1);
    // And it can be taken away.
    expect((await save({ whatsapp: '', email: 'help@mudarris.online' }).expect(200)).body.whatsapp).toBeNull();
  });

  it('refuses what nobody could be reached at, and everybody who is not an admin', async () => {
    const before = await shown();
    for (const b of [{ whatsapp: '0123', email: 'a@b.co' }, { whatsapp: '0501234567', email: 'a@b.co' }, { whatsapp: '', email: 'nobody' }, { whatsapp: '' }, { whatsapp: '', email: 'a@b.co', x: 1 }]) {
      const r = await save(b);
      expect(r.status).toBe(400);
      expect(r.body.error.code).toBe('validation_failed');
    }
    const teacher = await signupTeacher(app, 't@mail.com');
    expect((await save({ whatsapp: '', email: 'a@b.co' }, teacher.accessToken)).status).toBe(401);
    expect((await http().get('/admin/contact')).status).toBe(401);
    expect(await shown()).toEqual(before);
  });
});
