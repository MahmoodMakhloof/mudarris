import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { PublicPageService, SITEMAP_TTL_MS } from '../../src/public/public-page.service';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

/** A PNG header (signature + IHDR) padded to 1 KB: the API sniffs headers only. */
function png(width: number, height: number): Buffer {
  const b = Buffer.alloc(1024);
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]).copy(b, 0);
  b.writeUInt32BE(13, 8);
  b.write('IHDR', 12, 'latin1');
  b.writeUInt32BE(width, 16);
  b.writeUInt32BE(height, 20);
  b[24] = 8;
  b[25] = 6;
  return b;
}

const PAGE_KEYS = [
  'kind', 'slug', 'displayName', 'honorific', 'gender', 'subjects', 'gradesTaught', 'slogan', 'bio', 'contactPhone',
  'accent', 'logoUrl', 'coverUrl', 'links', 'registrationOpen', 'schedule', 'updatedAt',
].sort();

describe('GET /public/t/:slug and GET /public/sitemap', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  /** The sitemap memo reads CLOCK; each test starts past the previous test's cached copy. */
  let now = Date.parse('2026-12-02T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: CLOCK, value: () => now }] }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    now += SITEMAP_TTL_MS + 1;
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const applied = async (token: string, cmds: ReturnType<typeof cmd>[]) => {
    const r = await postCommands(app, token, cmds);
    expect(r.body.results.map((x) => x.status)).toEqual(cmds.map(() => 'applied'));
  };

  async function seedTeacher(email: string, slug: string) {
    const a = await signupTeacher(app, email);
    await http().put('/profile/slug').set(bearer(a.accessToken)).send({ slug }).expect(200);
    const active = randomUUID();
    const archived = randomUUID();
    await applied(a.accessToken, [
      cmd('profile.patch', { fields: { honorific: 'ustaz', subjects: ['math'], gradesTaught: ['1st_secondary'], slogan: 'العلم نور', bio: 'Bio', contactPhone: '01012345678' } }),
      cmd('teacher_link.set', { platform: 'youtube', url: 'https://youtube.com/x', sortOrder: 2 }),
      cmd('teacher_link.set', { platform: 'facebook', url: 'https://facebook.com/x', sortOrder: 1 }),
      cmd('group.create', {
        id: active, name: 'Sat group', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', isOnline: true,
        maxStudents: 30, billingMode: 'monthly', pricePerMonth: '300.00',
        schedule: [{ day: 'saturday', time: '16:00', durationMinutes: 90, location: 'Hall A' }],
      }),
      cmd('group.create', { id: archived, name: 'Old group', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' }),
    ]);
    await tdb.owner.query(`update groups set status = 'archived' where id = $1`, [archived]);
    return a;
  }

  it('a current slug returns exactly the page keys, active groups only, and no price/max/count key at any depth', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-page');
    const logo = await http().post('/profile/media/logo').set(bearer(a.accessToken)).set('Content-Type', 'image/png').send(png(256, 256));
    expect(logo.status).toBe(200);

    const r = await http().get('/public/t/mr-page');
    expect(r.status).toBe(200);
    expect(Object.keys(r.body).sort()).toEqual(PAGE_KEYS);
    expect(r.body).toMatchObject({
      kind: 'page',
      slug: 'mr-page',
      displayName: 'Teacher',
      honorific: 'ustaz',
      subjects: ['math'],
      gradesTaught: ['1st_secondary'],
      slogan: 'العلم نور',
      bio: 'Bio',
      contactPhone: '01012345678',
      accent: 'green',
      logoUrl: `/api/public/t/mr-page/media/logo?v=${logo.body.version}`,
      coverUrl: null,
      links: [
        { platform: 'facebook', url: 'https://facebook.com/x' },
        { platform: 'youtube', url: 'https://youtube.com/x' },
      ],
      registrationOpen: true,
    });
    expect(r.body.schedule).toHaveLength(1);
    expect(r.body.schedule[0]).toEqual({
      id: expect.any(String),
      name: 'Sat group',
      subject: 'Math',
      gradeYear: '1st_secondary',
      isOnline: true,
      full: false,
      slots: [{ day: 'saturday', time: '16:00', durationMinutes: 90, location: 'Hall A' }],
    });
    // The only id is the group's own, for the registration form.
    expect(deepKeys(r.body).filter((k) => /price|max|count|id$/i.test(k))).toEqual(['id']);
    expect(new Date(r.body.updatedAt).toISOString()).toBe(r.body.updatedAt);
  });

  it('a group is full at the limit the teacher set, and never without one', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-full');
    const full = async () => (await http().get('/public/t/mr-full')).body.schedule[0].full;
    const group = (await tdb.owner.query(`select id from groups where tenant_id = $1 and status = 'active'`, [a.tenantId])).rows[0].id;
    const students = [randomUUID(), randomUUID()];
    await applied(a.accessToken, [
      cmd('group.patch', { id: group, fields: { maxStudents: 2 } }),
      ...students.map((id, i) => cmd('student.create', { id, cardCode: `M7K2000${i}`, name: `Student ${i}`, groupId: group })),
    ]);
    expect(await full()).toBe(true);
    // One who left makes room.
    await applied(a.accessToken, [cmd('student.patch', { id: students[0], fields: { status: 'inactive' } })]);
    expect(await full()).toBe(false);
    await applied(a.accessToken, [cmd('student.patch', { id: students[0], fields: { status: 'active' } }), cmd('group.patch', { id: group, fields: { maxStudents: null } })]);
    expect(await full()).toBe(false);
  });

  it('pageShowSchedule:false gives schedule: []', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-hidden');
    await applied(a.accessToken, [cmd('profile.patch', { fields: { pageShowSchedule: false } })]);
    const r = await http().get('/public/t/mr-hidden');
    expect(r.status).toBe(200);
    expect(r.body.schedule).toEqual([]);
  });

  it('updatedAt is the latest of the profile, its links and its groups (archived ones included)', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-time');
    const at = async (sqlText: string) => ((await tdb.owner.query(sqlText, [a.tenantId])).rows[0].at as Date).toISOString();
    const page = async () => (await http().get('/public/t/mr-time')).body.updatedAt as string;
    // updated_at is stamped by a trigger (server now()), so each step is a real later write.
    await tdb.owner.query(`update groups set name = 'Older group' where tenant_id = $1 and status = 'archived'`, [a.tenantId]);
    expect(await page()).toBe(await at(`select updated_at as at from groups where tenant_id = $1 and status = 'archived'`));
    await applied(a.accessToken, [cmd('teacher_link.set', { platform: 'telegram', url: 'https://t.me/x' })]);
    expect(await page()).toBe(await at(`select updated_at as at from teacher_links where tenant_id = $1 and platform = 'telegram'`));
    await applied(a.accessToken, [cmd('profile.patch', { fields: { bio: 'New bio' } })]);
    expect(await page()).toBe(await at(`select updated_at as at from teacher_profiles where tenant_id = $1`));
  });

  it('an old slug after a rename a -> b returns {kind:"moved", slug:"b"}', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-old');
    await http().put('/profile/slug').set(bearer(a.accessToken)).send({ slug: 'mr-new' }).expect(200);
    const r = await http().get('/public/t/mr-old');
    expect([r.status, r.body]).toEqual([200, { kind: 'moved', slug: 'mr-new' }]);
    // any age: a history row far past the hold still redirects
    await tdb.owner.query(`update tenant_slug_history set changed_at = now() - interval '400 days' where old_slug = 'mr-old'`);
    expect((await http().get('/public/t/mr-old')).body).toEqual({ kind: 'moved', slug: 'mr-new' });
    expect((await http().get('/public/t/mr-new')).body.kind).toBe('page');
  });

  it('uppercase, Arabic, percent-encoded, too long and unknown slugs are 404 not_found', async () => {
    await seedTeacher('a@mail.com', 'upper');
    for (const path of ['/public/t/UPPER', '/public/t/%D8%A3', `/public/t/${'a'.repeat(65)}`, '/public/t/no-such-teacher', '/public/t/a', '/public/t/-bad-']) {
      const r = await http().get(path);
      expect([path, r.status, r.body.error?.code]).toEqual([path, 404, 'not_found']);
    }
  });

  it('a suspended tenant: page with registrationOpen:false, absent from the sitemap', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-susp');
    await seedTeacher('b@mail.com', 'mr-active');
    const c = await signupTeacher(app, 'c@mail.com'); // no slug: never listed
    await tdb.owner.query(`update tenants set status = 'suspended' where id = $1`, [a.tenantId]);

    const r = await http().get('/public/t/mr-susp');
    expect([r.status, r.body.kind, r.body.registrationOpen]).toEqual([200, 'page', false]);

    const s = await http().get('/public/sitemap');
    expect(s.status).toBe(200);
    expect(s.body).toEqual({ pages: [{ slug: 'mr-active', updatedAt: expect.any(String) }] });
    expect(s.body.pages[0].updatedAt).toBe((await http().get('/public/t/mr-active')).body.updatedAt);
    expect(c.tenantId).toBeDefined();
  });

  it('the sitemap is ordered by slug', async () => {
    await seedTeacher('z@mail.com', 'zz-teacher');
    await seedTeacher('a@mail.com', 'aa-teacher');
    await seedTeacher('m@mail.com', 'mm-teacher');
    const s = await http().get('/public/sitemap');
    expect(s.body.pages.map((p: { slug: string }) => p.slug)).toEqual(['aa-teacher', 'mm-teacher', 'zz-teacher']);
  });

  it('registration-form under the same prefix still routes', async () => {
    await seedTeacher('a@mail.com', 'mr-form');
    const r = await http().get('/public/t/mr-form/registration-form');
    expect(r.status).toBe(200);
    expect(r.body.formToken).toEqual(expect.any(String));
  });
  it('a history row whose owner now has no slug is 404', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-gone-old');
    await http().put('/profile/slug').set(bearer(a.accessToken)).send({ slug: 'mr-gone-new' }).expect(200);
    await tdb.owner.query(`update tenants set slug = null where id = $1`, [a.tenantId]);
    const r = await http().get('/public/t/mr-gone-old');
    expect([r.status, r.body.error?.code]).toEqual([404, 'not_found']);
  });

  it('slot items without a valid day, time or duration are dropped, not rendered', async () => {
    const a = await seedTeacher('a@mail.com', 'mr-slots');
    await tdb.owner.query(`update groups set schedule = $1::jsonb where tenant_id = $2 and status = 'active'`, [
      JSON.stringify([
        { day: 'sunday', time: '10:00', durationMinutes: 60 },
        { time: '11:00', durationMinutes: 60 },
        { day: 'funday', time: '11:00', durationMinutes: 60 },
        { day: 'monday', time: '25:00', durationMinutes: 60 },
        { day: 'monday', time: '12:00' },
        'junk',
        null,
      ]),
      a.tenantId,
    ]);
    const r = await http().get('/public/t/mr-slots');
    expect(r.body.schedule[0].slots).toEqual([{ day: 'sunday', time: '10:00', durationMinutes: 60 }]);
  });

  it('direction overrides never reach the page: refused at the door for new text, removed on the way out for stored text', async () => {
    const RLO = '\u202E';
    const ISOLATE = '\u2067';
    const a = await seedTeacher('a@mail.com', 'mr-bidi');
    // new text: the profile command stores it clean
    await applied(a.accessToken, [
      cmd('profile.patch', { fields: { displayName: `${RLO}Sami${RLO}`, slogan: `good${ISOLATE} teacher`, bio: `bio ${RLO}moc.live`, subjects: [`${RLO}math`] } }),
    ]);
    const stored = await tdb.owner.query('select display_name, slogan, bio, subjects from teacher_profiles where tenant_id = $1', [a.tenantId]);
    expect(stored.rows[0]).toEqual({ display_name: 'Sami', slogan: 'good teacher', bio: 'bio moc.live', subjects: ['math'] });

    // text stored before this rule, and text from commands that do not filter (group names and places)
    await tdb.owner.query('update teacher_profiles set display_name = $1, bio = $2 where tenant_id = $3', [`Sa${RLO}mi`, `${ISOLATE}old bio`, a.tenantId]);
    await tdb.owner.query(
      `update groups set name = $1, subject = $2, schedule = $3::jsonb where tenant_id = $4 and status = 'active'`,
      [`Sat${RLO} group`, `${RLO}Math`, JSON.stringify([{ day: 'saturday', time: '16:00', durationMinutes: 90, location: `Hall${RLO} A` }]), a.tenantId],
    );
    const page = (await http().get('/public/t/mr-bidi')).body;
    expect(page).toMatchObject({ displayName: 'Sami', bio: 'old bio', slogan: 'good teacher', subjects: ['math'] });
    expect(page.schedule[0]).toMatchObject({ name: 'Sat group', subject: 'Math' });
    expect(page.schedule[0].slots[0].location).toBe('Hall A');
    expect(JSON.stringify(page)).not.toMatch(/[\u202A-\u202E\u2066-\u2069]/);
  });

  it('the sitemap is memoised for 10 minutes and concurrent calls share one build', async () => {
    await seedTeacher('a@mail.com', 'aa-cache');
    const svc = app.get(PublicPageService);
    const build = jest.spyOn(svc as unknown as { buildSitemap: () => Promise<unknown> }, 'buildSitemap');
    try {
      const [r1, r2] = await Promise.all([http().get('/public/sitemap'), http().get('/public/sitemap')]);
      expect([r1.status, r2.status]).toEqual([200, 200]);
      expect(r1.body).toEqual(r2.body);
      expect(build).toHaveBeenCalledTimes(1);

      // Within the TTL a new tenant is not visible yet and nothing is rebuilt.
      await seedTeacher('b@mail.com', 'bb-cache');
      now += SITEMAP_TTL_MS - 1;
      expect((await http().get('/public/sitemap')).body.pages.map((p: { slug: string }) => p.slug)).toEqual(['aa-cache']);
      expect(build).toHaveBeenCalledTimes(1);

      now += 2;
      expect((await http().get('/public/sitemap')).body.pages.map((p: { slug: string }) => p.slug)).toEqual(['aa-cache', 'bb-cache']);
      expect(build).toHaveBeenCalledTimes(2);
    } finally {
      build.mockRestore();
    }
  });

  it('the 11th sitemap call in a minute from one IP is 429 rate_limited', async () => {
    for (let i = 0; i < 10; i++) expect((await http().get('/public/sitemap')).status).toBe(200);
    const r = await http().get('/public/sitemap');
    expect([r.status, r.body.error?.code]).toEqual([429, 'rate_limited']);
  });

  it('the 301st page call and the 301st media call in a minute from one IP are 429 rate_limited (envelope)', async () => {
    // Ruling P5-INTERNAL: a page call without X-Forwarded-For comes from the web tier inside the compose network and
    // is not limited; anything that passed Caddy carries the header and is. Both halves are asserted here.
    const viaCaddy = { 'X-Forwarded-For': '203.0.113.7' };
    for (let i = 0; i < 300; i++) await http().get('/public/t/no-such-slug').set(viaCaddy);
    const page = await http().get('/public/t/no-such-slug').set(viaCaddy);
    expect([page.status, page.body.error?.code]).toEqual([429, 'rate_limited']);
    expect(typeof page.body.error.message).toBe('string');
    const internal = await http().get('/public/t/no-such-slug');
    expect([internal.status, internal.body.error?.code]).toEqual([404, 'not_found']);
    for (let i = 0; i < 300; i++) await http().get('/public/t/no-such-slug/media/logo');
    const media = await http().get('/public/t/no-such-slug/media/logo');
    expect([media.status, media.body.error?.code]).toEqual([429, 'rate_limited']);
  }, 60_000);
});
