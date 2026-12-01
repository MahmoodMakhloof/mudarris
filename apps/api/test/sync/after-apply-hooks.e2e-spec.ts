import { INestApplication, Injectable, OnModuleInit } from '@nestjs/common';
import Redis from 'ioredis';
import { z } from 'zod';
import { loadEnv } from '../../src/config/env';
import { zUuid } from '../../src/common/uuid';
import { CommandRegistry } from '../../src/sync/commands/command.registry';
import { CommandRejection } from '../../src/sync/commands/command.types';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

/** What the hook observed: the handler's audit row (proves it runs after, in the same transaction). */
const seen: { id: string; handlerRowVisible: boolean; entityId?: string }[] = [];

/** Test-only handler writing one audit row, with an after-apply hook whose behaviour the payload picks. */
@Injectable()
class HookedCommands implements OnModuleInit {
  constructor(private readonly registry: CommandRegistry) {}
  onModuleInit(): void {
    const schema = z.object({ id: zUuid, hook: z.enum(['ok', 'reject', 'boom']) }).strict();
    this.registry.register({
      type: 'test.hooked',
      permission: null,
      schema,
      apply: async (ctx, p) => {
        await ctx.audit.record(ctx.trx, { tenantId: ctx.tenantId, actorType: 'staff', actorId: ctx.actor.sub, action: 'teacher_link.deleted', entity: 'test', entityId: p.id });
        return { entityId: p.id };
      },
    });
    this.registry.afterApply('test.hooked', async (ctx, payload, result) => {
      const p = schema.parse(payload);
      const row = await ctx.trx.selectFrom('audit_log').select('id').where('entity', '=', 'test').where('entity_id', '=', p.id).executeTakeFirst();
      seen.push({ id: p.id, handlerRowVisible: !!row, entityId: result.entityId });
      if (p.hook === 'reject') throw new CommandRejection('x', 'hook says no');
      if (p.hook === 'boom') throw new Error('hook exploded');
    });
  }
}

describe('after-apply hooks (command engine extension point)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { providers: [HookedCommands] }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    seen.length = 0;
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const testRows = async (id: string) => (await tdb.owner.query("select 1 from audit_log where entity = 'test' and entity_id = $1", [id])).rowCount;
  const stored = async (commandId: string) => (await tdb.owner.query('select status, result from sync_commands where command_id = $1', [commandId])).rows;

  it('registry lists the hooks of a type', () => {
    expect(app.get(CommandRegistry).hooksFor('test.hooked')).toHaveLength(1);
    expect(app.get(CommandRegistry).hooksFor('test.nothing')).toEqual([]);
  });

  it('a hook runs after the handler and sees its write; it does not run again on replay', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = '0b9c7a1e-3f7d-4c55-9a0e-6f0f6f0f6f01';
    const c = cmd('test.hooked', { id, hook: 'ok' });
    const r = await postCommands(app, a.accessToken, [c]);
    expect(r.body.results[0]).toMatchObject({ status: 'applied', entityId: id });
    expect(seen).toEqual([{ id, handlerRowVisible: true, entityId: id }]);
    expect(await testRows(id)).toBe(1);

    const again = await postCommands(app, a.accessToken, [c]);
    expect(again.body.results[0]).toMatchObject({ status: 'applied', replayed: true });
    expect(seen).toHaveLength(1);
  });

  it('a hook throwing CommandRejection rejects the command and rolls back the handler write', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = '0b9c7a1e-3f7d-4c55-9a0e-6f0f6f0f6f02';
    const c = cmd('test.hooked', { id, hook: 'reject' });
    const r = await postCommands(app, a.accessToken, [c]);
    expect(r.body.results[0]).toMatchObject({ status: 'rejected', code: 'x', message: 'hook says no' });
    expect(seen).toEqual([{ id, handlerRowVisible: true, entityId: id }]);
    expect(await testRows(id)).toBe(0);
    expect(await stored(c.commandId)).toEqual([{ status: 'rejected', result: expect.objectContaining({ status: 'rejected', code: 'x' }) }]);
  });

  it('a hook throwing any other error → retry, nothing stored', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = '0b9c7a1e-3f7d-4c55-9a0e-6f0f6f0f6f03';
    const c = cmd('test.hooked', { id, hook: 'boom' });
    const r = await postCommands(app, a.accessToken, [c]);
    expect(r.body.results[0]).toEqual({ commandId: c.commandId, status: 'retry' });
    expect(await testRows(id)).toBe(0);
    expect(await stored(c.commandId)).toEqual([]);
  });
});
