import { randomUUID } from 'node:crypto';
import { INestApplication, Injectable, Logger, OnModuleInit } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { sql } from 'kysely';
import { z } from 'zod';
import { apiError } from '../../src/common/api-error';
import { loadEnv } from '../../src/config/env';
import { CommandRegistry } from '../../src/sync/commands/command.registry';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

/** Test-only handler: always fails with a plain (unmapped) Error. */
@Injectable()
class BoomCommands implements OnModuleInit {
  constructor(private readonly registry: CommandRegistry) {}
  onModuleInit(): void {
    this.registry.register({
      type: 'test.boom',
      permission: null,
      schema: z.object({}),
      apply: async () => {
        throw new Error('boom');
      },
    });
  }
}

/** Test-only handler: reused-service style 4xx HttpException. */
@Injectable()
class NotFoundCommands implements OnModuleInit {
  constructor(private readonly registry: CommandRegistry) {}
  onModuleInit(): void {
    this.registry.register({
      type: 'test.http404',
      permission: null,
      schema: z.object({}),
      apply: async () => {
        throw apiError(404, 'not_found', 'Thing not found');
      },
    });
  }
}

/** Test-only handler whose schema refine throws (R10). */
@Injectable()
class ThrowingSchemaCommands implements OnModuleInit {
  constructor(private readonly registry: CommandRegistry) {}
  onModuleInit(): void {
    this.registry.register({
      type: 'test.throwing_schema',
      permission: null,
      schema: z.object({}).refine(() => {
        throw new RangeError('bad');
      }),
      apply: async () => ({}),
    });
  }
}

/** Test-only handlers: a Postgres data exception (class 22) and transient 408/429 HttpExceptions. */
@Injectable()
class DataExceptionCommands implements OnModuleInit {
  constructor(private readonly registry: CommandRegistry) {}
  onModuleInit(): void {
    this.registry.register({
      type: 'test.year_zero',
      permission: null,
      schema: z.object({}),
      apply: async (ctx) => {
        await sql`select '0000-01-01'::date`.execute(ctx.trx); // 22008 datetime_field_overflow
        return {};
      },
    });
    for (const status of [408, 429]) {
      this.registry.register({
        type: `test.http${status}`,
        permission: null,
        schema: z.object({}),
        apply: async () => {
          throw apiError(status, status === 429 ? 'rate_limited' : 'timeout', 'Try later');
        },
      });
    }
  }
}

describe('POST /sync/commands', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { providers: [BoomCommands, NotFoundCommands, ThrowingSchemaCommands, DataExceptionCommands] }));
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
  async function addStudent(token: string, name: string): Promise<string> {
    const r = await http().post('/students').set(bearer(token)).send({ name });
    expect(r.status).toBe(201);
    return r.body.id;
  }
  async function nameOf(token: string, id: string): Promise<string> {
    const r = await http().get(`/students/${id}`).set(bearer(token));
    expect(r.status).toBe(200);
    return r.body.name;
  }
  async function counts(tenantId: string) {
    const q = async (sqlText: string) => (await tdb.owner.query(sqlText, [tenantId])).rows[0];
    return {
      changes: Number((await q('select count(*)::int as n from sync_changes where tenant_id = $1')).n),
      commands: Number((await q('select count(*)::int as n from sync_commands where tenant_id = $1')).n),
      lastSeq: Number((await q('select coalesce(max(last_seq), 0) as n from tenant_sync_state where tenant_id = $1')).n),
    };
  }
  async function staffSession(ownerToken: string, email: string, role: string): Promise<string> {
    const created = await http().post('/staff').set(bearer(ownerToken)).send({ email, displayName: 'Staff', role });
    expect(created.status).toBe(201);
    const initial = created.body.initialPassword;
    const l = await http().post('/auth/login').send({ email, password: initial });
    await http()
      .post('/auth/change-password')
      .set(bearer(l.body.accessToken))
      .send({ currentPassword: initial, newPassword: 'newsecret123', refreshToken: l.body.refreshToken })
      .expect(204);
    const rf = await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken });
    return rf.body.accessToken;
  }

  it('a schema that throws becomes a stored validation_failed, not retry (R10)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    const first = await postCommands(app, a.accessToken, [cmd('test.throwing_schema', {}, { commandId: id }), cmd('test.throwing_schema', {})]);
    expect(first.body.results.map((r) => [r.status, r.code])).toEqual([['rejected', 'validation_failed'], ['rejected', 'validation_failed']]);
    const again = await postCommands(app, a.accessToken, [cmd('test.throwing_schema', {}, { commandId: id })]);
    expect(again.body.results[0]).toMatchObject({ status: 'rejected', code: 'validation_failed', replayed: true });
  });

  it('applies student.patch: per-command result, row updated, seq = feed head', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = await addStudent(a.accessToken, 'Omar');
    const c = cmd('student.patch', { id, fields: { name: 'Omar Ali' } });

    const r = await postCommands(app, a.accessToken, [c]);
    expect(r.status).toBe(200);
    expect(r.body.results).toEqual([{ commandId: c.commandId, status: 'applied', entityId: id }]);
    expect(await nameOf(a.accessToken, id)).toBe('Omar Ali');

    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(r.body.seq).toBe(feed.body.next);
    expect(r.body.seq).toBe(4); // 1 = signup profile, 2 = signup billing summary, 3 = student insert, 4 = patch
  });

  it('rejects unknown types, invalid payloads and unknown ids per command (stored)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = await addStudent(a.accessToken, 'Omar');
    const cs = [
      cmd('foo.bar', {}),
      cmd('student.patch', { id, fields: {} }),
      cmd('student.patch', { id, fields: { name: '' } }),
      cmd('student.patch', { id: 'not-a-uuid', fields: { name: 'X' } }),
      cmd('student.patch', { id: randomUUID(), fields: { name: 'X' } }),
    ];
    const r = await postCommands(app, a.accessToken, cs);
    expect(r.status).toBe(200);
    expect(r.body.results.map((x) => [x.status, x.code])).toEqual([
      ['rejected', 'unknown_command'],
      ['rejected', 'validation_failed'],
      ['rejected', 'validation_failed'],
      ['rejected', 'validation_failed'],
      ['rejected', 'not_found'],
    ]);
    for (const x of r.body.results) expect(typeof x.message).toBe('string');
    expect((await counts(a.tenantId)).commands).toBe(5);
    expect(await nameOf(a.accessToken, id)).toBe('Omar');
  });

  it('forbids a cashier (no edit_students) per command; row unchanged', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = await addStudent(a.accessToken, 'Omar');
    const cashier = await staffSession(a.accessToken, 'c@mail.com', 'cashier');
    const r = await postCommands(app, cashier, [cmd('student.patch', { id, fields: { name: 'Hacked' } })]);
    expect(r.status).toBe(200);
    expect(r.body.results[0]).toMatchObject({ status: 'rejected', code: 'forbidden' });
    expect(await nameOf(a.accessToken, id)).toBe('Omar');
  });

  it('isolates commands with savepoints: [bad, good] -> [rejected, applied]', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = await addStudent(a.accessToken, 'Omar');
    const r = await postCommands(app, a.accessToken, [
      cmd('student.patch', { id: randomUUID(), fields: { name: 'Nobody' } }),
      cmd('student.patch', { id, fields: { name: 'Omar Ali' } }),
    ]);
    expect(r.body.results.map((x) => x.status)).toEqual(['rejected', 'applied']);
    expect(await nameOf(a.accessToken, id)).toBe('Omar Ali');
  });

  it('an unexpected error stops the loop: [applied, retry, retry], earlier work commits, retry not stored', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const s1 = await addStudent(a.accessToken, 'One');
    const s2 = await addStudent(a.accessToken, 'Two');
    const r = await postCommands(app, a.accessToken, [
      cmd('student.patch', { id: s1, fields: { name: 'One!' } }),
      cmd('test.boom', {}),
      cmd('student.patch', { id: s2, fields: { name: 'Two!' } }),
    ]);
    expect(r.status).toBe(200);
    expect(r.body.results.map((x) => x.status)).toEqual(['applied', 'retry', 'retry']);
    expect(await nameOf(a.accessToken, s1)).toBe('One!');
    expect(await nameOf(a.accessToken, s2)).toBe('Two');
    expect((await counts(a.tenantId)).commands).toBe(1);
    expect(r.body.seq).toBe(5); // 2 signup rows + 2 student inserts + the one applied patch
  });

  it('validates the envelope: not an object, 0 or 101 commands, non-object entries, bad commandIds -> 400; 401 without a token', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = await addStudent(a.accessToken, 'Omar');
    const many = Array.from({ length: 101 }, () => cmd('student.patch', { id, fields: { name: 'X' } }));
    const bad: unknown[] = [
      { commands: [] },
      { commands: many },
      { commands: 'nope' },
      { commands: [42] },
      { commands: [{ ...cmd('student.patch', {}), commandId: 'nope' }] },
      { commands: [{ type: 'student.patch', payload: {}, clientTs: new Date().toISOString() }] },
      {},
      [],
    ];
    for (const body of bad) {
      const r = await http().post('/sync/commands').set(bearer(a.accessToken)).send(body as object);
      expect([r.status, r.body.error?.code]).toEqual([400, 'validation_failed']);
    }
    expect((await counts(a.tenantId)).commands).toBe(0);
    expect((await http().post('/sync/commands').send({ commands: [] })).status).toBe(401);
  });

  it('a bad type, missing payload or bad clientTs is a per-command stored rejection, not a whole-batch 400', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = await addStudent(a.accessToken, 'Omar');
    const good = cmd('student.patch', { id, fields: { name: 'Omar A' } });
    const batch = [
      { ...cmd('student.patch', { id, fields: { name: 'X' } }), clientTs: 'yesterday' },
      { ...cmd('student.patch', { id, fields: { name: 'Y' } }), clientTs: '0000-01-01T00:00:00Z' }, // Postgres rejects year 0
      { ...cmd('student.patch', { id, fields: { name: 'Z' } }), type: 5 },
      { ...cmd('student.patch', {}), type: '' },
      { commandId: randomUUID(), type: 'student.patch', clientTs: new Date().toISOString() }, // no payload
      good,
    ];
    const send = () => http().post('/sync/commands').set(bearer(a.accessToken)).send({ commands: batch });
    const r = await send();
    expect(r.status).toBe(200);
    expect(r.body.results.map((x: { status: string; code?: string }) => [x.status, x.code])).toEqual([
      ['rejected', 'validation_failed'],
      ['rejected', 'validation_failed'],
      ['rejected', 'validation_failed'],
      ['rejected', 'validation_failed'],
      ['rejected', 'validation_failed'],
      ['applied', undefined],
    ]);
    expect(r.body.results[0].message).toMatch(/clientTs/);
    expect(r.body.results[2].message).toMatch(/type/);
    expect(r.body.results[4].message).toMatch(/payload/);
    expect(await nameOf(a.accessToken, id)).toBe('Omar A');
    expect((await counts(a.tenantId)).commands).toBe(6);
    // Replay-stable: the identical batch returns the stored rejections.
    const again = await send();
    expect(again.body.results.map((x: { replayed?: boolean }) => x.replayed)).toEqual([true, true, true, true, true, true]);
    expect(again.body.results.map((x: { code?: string }) => x.code)).toEqual(r.body.results.map((x: { code?: string }) => x.code));
    expect((await counts(a.tenantId)).commands).toBe(6);
  });

  it('a Postgres data exception (class 22) is a stored validation_failed, never retry (I1)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const c = cmd('test.year_zero', {});
    const r = await postCommands(app, a.accessToken, [c, cmd('test.year_zero', {})]);
    expect(r.body.results.map((x) => [x.status, x.code])).toEqual([['rejected', 'validation_failed'], ['rejected', 'validation_failed']]);
    const again = await postCommands(app, a.accessToken, [c]);
    expect(again.body.results[0]).toMatchObject({ status: 'rejected', code: 'validation_failed', replayed: true });
  });

  it('a year-0 attendance date is a stored validation_failed, replay-stable (I1)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const studentId = await addStudent(a.accessToken, 'Omar');
    const groupId = randomUUID();
    await postCommands(app, a.accessToken, [
      cmd('group.create', { id: groupId, name: 'G', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' }),
    ]);
    const c = cmd('attendance.mark', { studentId, groupId, date: '0000-01-01', status: 'present' });
    const r = await postCommands(app, a.accessToken, [c]);
    expect(r.body.results[0]).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    const again = await postCommands(app, a.accessToken, [c]);
    expect(again.body.results[0]).toMatchObject({ status: 'rejected', code: 'validation_failed', replayed: true });
    expect((await tdb.owner.query('select count(*)::int as n from attendance')).rows[0].n).toBe(0);
  });

  it('408 / 429 HttpExceptions from reused service code are transient: retry, not stored', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    for (const type of ['test.http408', 'test.http429']) {
      const r = await postCommands(app, a.accessToken, [cmd(type, {})]);
      expect(r.body.results[0].status).toBe('retry');
    }
    expect((await counts(a.tenantId)).commands).toBe(0);
  });

  it('accepts bodies up to 512 KB on this route only', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const big = (kb: number) => [cmd('test.noop', { pad: 'x'.repeat(kb * 1024) })];
    const ok = await http().post('/sync/commands').set(bearer(a.accessToken)).send({ commands: big(300) });
    expect(ok.status).toBe(200);
    expect(ok.body.results[0]).toMatchObject({ status: 'rejected', code: 'unknown_command' });
    const tooBig = await http().post('/sync/commands').set(bearer(a.accessToken)).send({ commands: big(600) });
    expect([tooBig.status, tooBig.body.error?.code]).toEqual([413, 'payload_too_large']);
    const malformed = await http().post('/sync/commands').set(bearer(a.accessToken)).set('Content-Type', 'application/json').send('{"commands": [');
    expect([malformed.status, malformed.body.error?.code]).toEqual([400, 'bad_request']);
    // Other routes keep the default limit.
    const other = await http().post('/students').set(bearer(a.accessToken)).send({ name: 'x', pad: 'x'.repeat(300 * 1024) });
    expect([other.status, other.body.error?.code]).toEqual([413, 'payload_too_large']);
  });

  it('Review Focus 2: a replayed batch returns stored results with replayed:true and writes nothing', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const s1 = await addStudent(a.accessToken, 'One');
    const X = [cmd('student.patch', { id: s1, fields: { name: 'One!' } }), cmd('student.patch', { id: randomUUID(), fields: { name: 'Ghost' } })];

    const first = await postCommands(app, a.accessToken, X);
    expect(first.body.results.map((x) => x.status)).toEqual(['applied', 'rejected']);
    expect(first.body.results.some((x) => x.replayed)).toBe(false);
    const before = await counts(a.tenantId);

    const again = await postCommands(app, a.accessToken, X);
    expect(again.status).toBe(200);
    expect(again.body.results).toEqual(first.body.results.map((x) => ({ ...x, replayed: true })));
    expect(again.body.seq).toBe(first.body.seq);
    expect(await counts(a.tenantId)).toEqual(before);

    // Same command id, different payload -> command_id_reused (not stored).
    const reused = await postCommands(app, a.accessToken, [cmd('student.patch', { id: s1, fields: { name: 'Other' } }, { commandId: X[0].commandId })]);
    expect(reused.body.results[0]).toMatchObject({ commandId: X[0].commandId, status: 'rejected', code: 'command_id_reused' });
    expect(reused.body.results[0].replayed).toBeUndefined();
    expect(await nameOf(a.accessToken, s1)).toBe('One!');
    expect(await counts(a.tenantId)).toEqual(before);

    // Key order in the payload does not change the hash.
    const reordered = { ...X[0], payload: { fields: { name: 'One!' }, id: s1 } };
    const r2 = await postCommands(app, a.accessToken, [reordered]);
    expect(r2.body.results[0]).toMatchObject({ status: 'applied', replayed: true });
  });

  it('Review Focus 2: two identical batches sent concurrently apply once', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const s1 = await addStudent(a.accessToken, 'One');
    const s2 = await addStudent(a.accessToken, 'Two');
    const before = await counts(a.tenantId);
    const X = [cmd('student.patch', { id: s1, fields: { name: 'One!' } }), cmd('student.patch', { id: s2, fields: { name: 'Two!' } })];

    const [r1, r2] = await Promise.all([postCommands(app, a.accessToken, X), postCommands(app, a.accessToken, X)]);
    expect([r1.status, r2.status]).toEqual([200, 200]);
    const fresh = [r1, r2].filter((r) => r.body.results.every((x) => !x.replayed));
    const replayed = [r1, r2].filter((r) => r.body.results.every((x) => x.replayed === true));
    expect([fresh.length, replayed.length]).toEqual([1, 1]);
    expect(fresh[0].body.results.map((x) => x.status)).toEqual(['applied', 'applied']);

    const after = await counts(a.tenantId);
    expect(after.lastSeq).toBe(before.lastSeq + 2);
    expect(after.commands).toBe(2);
  });

  it('maps a thrown 4xx HttpException to a stored, replay-stable rejection (R8)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const c = cmd('test.http404', {});
    const r1 = await postCommands(app, a.accessToken, [c]);
    expect(r1.body.results).toEqual([{ commandId: c.commandId, status: 'rejected', code: 'not_found', message: 'Thing not found' }]);
    expect((await counts(a.tenantId)).commands).toBe(1);
    const r2 = await postCommands(app, a.accessToken, [c]);
    expect(r2.body.results).toEqual([{ ...r1.body.results[0], replayed: true }]);
  });

  it('a type containing NUL is a per-command validation_failed, stored without raw NUL, replay-stable (R3)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = await addStudent(a.accessToken, 'Omar');
    const bad = cmd('a\u0000b', {});
    const good = cmd('student.patch', { id, fields: { name: 'Omar Ali' } });
    const r1 = await postCommands(app, a.accessToken, [bad, good]);
    expect(r1.status).toBe(200);
    expect(r1.body.results.map((x) => [x.status, x.code])).toEqual([
      ['rejected', 'validation_failed'],
      ['applied', undefined],
    ]);
    const stored = await tdb.owner.query('select type, result::text as result from sync_commands where command_id = $1', [bad.commandId]);
    expect(stored.rows).toHaveLength(1);
    expect(stored.rows[0].type).not.toContain('\u0000');
    expect(stored.rows[0].result).not.toContain('\\u0000');
    const r2 = await postCommands(app, a.accessToken, [bad, good]);
    expect(r2.status).toBe(200);
    expect(r2.body.results).toEqual(r1.body.results.map((x) => ({ ...x, replayed: true })));
  });

  it('logs a pg-mapped rejection at warn with SQLSTATE and command type, no payload (R3)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    try {
      const r = await postCommands(app, a.accessToken, [cmd('test.year_zero', { secret: 'PAYLOAD-MARKER' })]);
      expect(r.body.results[0]).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      const lines = warn.mock.calls.map((c) => String(c[0]));
      const line = lines.find((l) => l.includes('22008'));
      expect(line).toBeDefined();
      expect(line).toContain('test.year_zero');
      expect(lines.join('\n')).not.toContain('PAYLOAD-MARKER');
    } finally {
      warn.mockRestore();
    }
  });
});
