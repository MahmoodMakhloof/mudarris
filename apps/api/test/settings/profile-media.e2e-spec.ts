import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { OBJECT_STORE, type ObjectStore } from '../../src/storage/object-store';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

/** A PNG header (signature + IHDR) padded to `bytes`: the API sniffs headers only. */
function png(width: number, height: number, bytes = 1024): Buffer {
  const b = Buffer.alloc(bytes);
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(b, 0);
  b.writeUInt32BE(13, 8);
  b.write('IHDR', 12, 'latin1');
  b.writeUInt32BE(width, 16);
  b.writeUInt32BE(height, 20);
  b[24] = 8;
  b[25] = 6;
  for (let i = 33; i < bytes; i++) b[i] = (i * 31) & 0xff;
  return b;
}

describe('teacher page fields and media (logo/cover)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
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

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const upload = (t: string, kind: string, body: Buffer, type = 'image/png') =>
    http().post(`/profile/media/${kind}`).set(bearer(t)).set('Content-Type', type).send(body);
  const publicGet = (slug: string, kind: string, v?: string) =>
    http()
      .get(`/public/t/${slug}/media/${kind}`)
      .query(v === undefined ? {} : { v })
      .buffer(true)
      .parse((res, cb) => {
        const chunks: Buffer[] = [];
        res.on('data', (c: Buffer) => chunks.push(c));
        res.on('end', () => cb(null, Buffer.concat(chunks)));
      });

  const lastSeq = async (tenantId: string) =>
    Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id=$1', [tenantId])).rows[0]?.last_seq ?? 0);

  async function teacherWithSlug(email: string, slug: string) {
    const a = await signupTeacher(app, email);
    await http().put('/profile/slug').set(bearer(a.accessToken)).send({ slug }).expect(200);
    return a;
  }

  it('an owner uploads a 256x256 PNG logo: 200, versioned in GET /profile and the feed, audited, stored under the tenant prefix', async () => {
    const a = await teacherWithSlug('a@mail.com', 'mr-logo');
    const seq0 = await lastSeq(a.tenantId);
    const body = png(256, 256);
    const r = await upload(a.accessToken, 'logo', body);
    expect(r.status).toBe(200);
    expect(r.body).toEqual({ kind: 'logo', version: expect.stringMatching(/^[0-9a-f]{16}$/) });

    const p = (await http().get('/profile').set(bearer(a.accessToken))).body;
    expect(p).toMatchObject({ accent: 'green', pageShowSchedule: true, logoVersion: r.body.version, coverVersion: null });

    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    const change = feed.body.changes.find((c: { entity: string }) => c.entity === 'teacher_profiles');
    expect(change.data).toMatchObject({ logoVersion: r.body.version, coverVersion: null });
    expect(await lastSeq(a.tenantId)).toBeGreaterThan(seq0);

    const audit = await tdb.owner.query("select data from audit_log where tenant_id=$1 and action='settings.media_changed'", [a.tenantId]);
    expect(audit.rows).toHaveLength(1);
    expect(audit.rows[0].data).toEqual({ kind: 'logo', before: null, after: expect.stringMatching(/^[0-9a-f]{64}$/) });
    const sha = audit.rows[0].data.after as string;
    expect(sha.slice(0, 16)).toBe(r.body.version);
    const store = app.get<ObjectStore>(OBJECT_STORE);
    expect(await store.get(`t/${a.tenantId}/brand/logo-${sha}`)).toEqual({ body, contentType: 'image/png' });
  });

  it('rejects SVG and type mismatches (415), wrong sizes (400), oversized bodies (413)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const svg = Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>');
    const s = await upload(a.accessToken, 'logo', svg, 'image/png');
    expect([s.status, s.body.error?.code]).toEqual([415, 'unsupported_media']);
    const svgType = await upload(a.accessToken, 'logo', svg, 'image/svg+xml');
    expect([svgType.status, svgType.body.error?.code]).toEqual([415, 'unsupported_media']);
    const mismatch = await upload(a.accessToken, 'logo', png(256, 256), 'image/jpeg');
    expect([mismatch.status, mismatch.body.error?.code]).toEqual([415, 'unsupported_media']);

    const small = await upload(a.accessToken, 'logo', png(100, 100));
    expect([small.status, small.body.error?.code]).toEqual([400, 'validation_failed']);
    const big = await upload(a.accessToken, 'logo', png(256, 256, 600 * 1024));
    expect([big.status, big.body.error?.code]).toEqual([400, 'validation_failed']);
    const coverShort = await upload(a.accessToken, 'cover', png(1200, 300));
    expect([coverShort.status, coverShort.body.error?.code]).toEqual([400, 'validation_failed']);
    const huge = await upload(a.accessToken, 'cover', png(1200, 400, 2 * 1024 * 1024));
    expect([huge.status, huge.body.error?.code]).toEqual([413, 'payload_too_large']);
    const badKind = await upload(a.accessToken, 'avatar', png(256, 256));
    expect(badKind.status).toBe(404);

    const p = (await http().get('/profile').set(bearer(a.accessToken))).body;
    expect([p.logoVersion, p.coverVersion]).toEqual([null, null]);
    expect((await tdb.owner.query("select 1 from audit_log where action='settings.media_changed'")).rowCount).toBe(0);
  });

  it('an assistant without manage_settings gets 403; no token gets 401', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const t = await staffSession(app, a.accessToken, { email: 'asst@mail.com', role: 'assistant' });
    expect((await upload(t, 'logo', png(256, 256))).status).toBe(403);
    expect((await http().delete('/profile/media/logo').set(bearer(t))).status).toBe(403);
    expect((await http().post('/profile/media/logo').set('Content-Type', 'image/png').send(png(256, 256))).status).toBe(401);
  });

  it('public GET streams identical bytes with safe headers; immutable only for the current v', async () => {
    const a = await teacherWithSlug('a@mail.com', 'mr-cover');
    const body = png(1200, 400, 4096);
    const r = await upload(a.accessToken, 'cover', body);
    expect(r.status).toBe(200);
    const v = r.body.version as string;

    const ok = await publicGet('mr-cover', 'cover', v);
    expect(ok.status).toBe(200);
    expect(Buffer.compare(ok.body as Buffer, body)).toBe(0);
    expect(ok.headers['content-type']).toBe('image/png');
    expect(ok.headers['x-content-type-options']).toBe('nosniff');
    expect(ok.headers['content-security-policy']).toBe("default-src 'none'; sandbox");
    expect(ok.headers['cross-origin-resource-policy']).toBe('cross-origin');
    expect(ok.headers['cache-control']).toBe('public, max-age=31536000, immutable');

    const stale = await publicGet('mr-cover', 'cover', '0000000000000000');
    expect(stale.status).toBe(200);
    expect(stale.headers['cache-control']).toBe('public, max-age=60');
    expect((await publicGet('mr-cover', 'cover')).headers['cache-control']).toBe('public, max-age=60');

    expect((await publicGet('mr-cover', 'logo')).status).toBe(404);
    expect((await publicGet('no-such-teacher', 'cover')).status).toBe(404);
    expect((await publicGet('mr-cover', 'avatar')).status).toBe(404);

    // Only the current slug resolves, not history.
    await http().put('/profile/slug').set(bearer(a.accessToken)).send({ slug: 'mr-cover-2' }).expect(200);
    expect((await publicGet('mr-cover', 'cover', v)).status).toBe(404);
    expect((await publicGet('mr-cover-2', 'cover', v)).status).toBe(200);
  });

  it('a replacement deletes the previous object; DELETE clears (204), then public GET 404 and DELETE again 404', async () => {
    const a = await teacherWithSlug('a@mail.com', 'mr-del');
    const store = app.get<ObjectStore>(OBJECT_STORE);
    const first = await upload(a.accessToken, 'logo', png(256, 256));
    const second = await upload(a.accessToken, 'logo', png(512, 512));
    expect(second.status).toBe(200);
    expect(second.body.version).not.toBe(first.body.version);
    const audit = await tdb.owner.query("select data from audit_log where action='settings.media_changed' order by at, id");
    const [sha1, sha2] = [audit.rows[0].data.after as string, audit.rows[1].data.after as string];
    expect(audit.rows[1].data.before).toBe(sha1);
    expect(await store.get(`t/${a.tenantId}/brand/logo-${sha1}`)).toBeNull();
    expect(await store.get(`t/${a.tenantId}/brand/logo-${sha2}`)).not.toBeNull();

    const seqBefore = await lastSeq(a.tenantId);
    const del = await http().delete('/profile/media/logo').set(bearer(a.accessToken));
    expect(del.status).toBe(204);
    expect(await lastSeq(a.tenantId)).toBeGreaterThan(seqBefore);
    expect((await http().get('/profile').set(bearer(a.accessToken))).body.logoVersion).toBeNull();
    expect(await store.get(`t/${a.tenantId}/brand/logo-${sha2}`)).toBeNull();
    const last = await tdb.owner.query("select data from audit_log where action='settings.media_changed' order by at desc, id desc limit 1");
    expect(last.rows[0].data).toEqual({ kind: 'logo', before: sha2, after: null });

    expect((await publicGet('mr-del', 'logo', second.body.version)).status).toBe(404);
    const again = await http().delete('/profile/media/logo').set(bearer(a.accessToken));
    expect([again.status, again.body.error?.code]).toEqual([404, 'not_found']);
  });

  it('profile.patch sets accent and pageShowSchedule; an unknown accent is validation_failed', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const ok = await postCommands(app, a.accessToken, [cmd('profile.patch', { fields: { accent: 'pink', pageShowSchedule: false } })]);
    expect(ok.body.results[0].status).toBe('applied');
    const p = (await http().get('/profile').set(bearer(a.accessToken))).body;
    expect(p).toMatchObject({ accent: 'pink', pageShowSchedule: false });
    const bad = await postCommands(app, a.accessToken, [
      cmd('profile.patch', { fields: { accent: 'champagne' } }),
      cmd('profile.patch', { fields: { pageShowSchedule: 'no' } }),
    ]);
    expect(bad.body.results.map((x) => [x.status, x.code])).toEqual([
      ['rejected', 'validation_failed'],
      ['rejected', 'validation_failed'],
    ]);
  });

  it('the database rejects a half-set media pair and a bad sha', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    await expect(tdb.owner.query("update teacher_profiles set logo_sha256 = repeat('a', 64) where tenant_id=$1", [a.tenantId])).rejects.toThrow();
    await expect(
      tdb.owner.query("update teacher_profiles set cover_sha256 = 'XYZ', cover_type = 'image/png' where tenant_id=$1", [a.tenantId]),
    ).rejects.toThrow();
    await expect(
      tdb.owner.query("update teacher_profiles set cover_sha256 = repeat('a', 64), cover_type = 'image/gif' where tenant_id=$1", [a.tenantId]),
    ).rejects.toThrow();
    await expect(tdb.owner.query("update teacher_profiles set accent = 'champagne' where tenant_id=$1", [a.tenantId])).rejects.toThrow();
  });
});
