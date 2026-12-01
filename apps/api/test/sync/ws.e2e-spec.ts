import { randomUUID } from 'node:crypto';
import { AddressInfo } from 'node:net';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { sign } from 'jsonwebtoken';
import WebSocket from 'ws';
import { loadEnv } from '../../src/config/env';
import { SYNC_WS_AUTH_TIMEOUT_MS, SYNC_WS_HEARTBEAT_MS } from '../../src/sync/ws/sync.gateway';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

type Frame = Record<string, unknown>;

describe('WebSocket /sync/ws', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let port: number;
  const open: WebSocket[] = [];

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, {
      // Generous: a slow CI box must never trip the auth timer in tests that are not about it.
      overrides: [{ token: SYNC_WS_AUTH_TIMEOUT_MS, value: 2000 }],
    }));
    await app.listen(0);
    port = (app.getHttpServer().address() as AddressInfo).port;
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    for (const s of open) s.terminate();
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

  /** Connects and collects frames; `closed` resolves with the close code. */
  function connect(opts: { port?: number; autoPong?: boolean } = {}) {
    const ws = new WebSocket(`ws://127.0.0.1:${opts.port ?? port}/sync/ws`, { autoPong: opts.autoPong ?? true });
    open.push(ws);
    const frames: Frame[] = [];
    const waiters: (() => void)[] = [];
    ws.on('message', (d) => {
      frames.push(JSON.parse(d.toString()));
      waiters.splice(0).forEach((w) => w());
    });
    const closed = new Promise<number>((res) => ws.on('close', (c) => res(c)));
    const opened = new Promise<void>((res, rej) => {
      ws.on('open', () => res());
      ws.on('error', rej);
    });
    const next = (ms: number): Promise<Frame | null> =>
      new Promise((res) => {
        if (frames.length) return res(frames.shift()!);
        const t = setTimeout(() => res(null), ms);
        waiters.push(() => {
          clearTimeout(t);
          res(frames.shift() ?? null);
        });
      });
    return { ws, opened, closed, next };
  }
  async function authed(token: string, opts: { port?: number; autoPong?: boolean } = {}) {
    const c = connect(opts);
    await c.opened;
    c.ws.send(JSON.stringify({ type: 'auth', token }));
    return c;
  }
  const addStudent = async (token: string, name = 'Omar') => {
    const r = await http().post('/students').set(bearer(token)).send({ name });
    expect(r.status).toBe(201);
  };

  it('hello with the tenant seq, then a changes nudge after a write', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    const c = await authed(t.accessToken);
    const hello = await c.next(2000);
    expect(hello).toMatchObject({ type: 'hello' });
    const head = hello!.seq as number;
    expect(head).toBe((await http().get('/sync/changes?after=0').set(bearer(t.accessToken))).body.next);
    await addStudent(t.accessToken);
    expect(await c.next(2000)).toEqual({ type: 'changes', seq: head + 1 });
  });

  it("another tenant's socket receives nothing", async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const cb = await authed(b.accessToken);
    expect((await cb.next(2000))?.type).toBe('hello');
    await addStudent(a.accessToken);
    expect(await cb.next(500)).toBeNull();
  });

  it('invalid token and non-auth first frame close with 4401', async () => {
    const bad = connect();
    await bad.opened;
    bad.ws.send(JSON.stringify({ type: 'auth', token: 'nope' }));
    expect(await bad.closed).toBe(4401);

    const other = connect();
    await other.opened;
    other.ws.send(JSON.stringify({ type: 'ping' }));
    expect(await other.closed).toBe(4401);

  });

  it('a family device token is rejected', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    const s = await http().post('/students').set(bearer(t.accessToken)).send({ name: 'Omar' });
    const codes = await http().get(`/students/${s.body.id}/access-codes`).set(bearer(t.accessToken));
    const red = await http().post('/family/redeem').send({ code: codes.body.parent, deviceName: 'Phone' });
    expect(red.status).toBe(200);
    const c = await authed(red.body.deviceToken);
    expect(await c.closed).toBe(4401);
  });

  it("a disabled assistant's still-valid access token is rejected", async () => {
    const owner = await signupTeacher(app, 'a@mail.com');
    const created = await http()
      .post('/staff')
      .set(bearer(owner.accessToken))
      .send({ email: 'asst@mail.com', displayName: 'A', role: 'assistant', permissions: ['view_groups'] });
    const initial = created.body.initialPassword;
    const l = await http().post('/auth/login').send({ email: 'asst@mail.com', password: initial });
    await http()
      .post('/auth/change-password')
      .set(bearer(l.body.accessToken))
      .send({ currentPassword: initial, newPassword: 'newsecret123', refreshToken: l.body.refreshToken })
      .expect(204);
    const rf = await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken });
    const token = rf.body.accessToken;
    const ok = await authed(token);
    expect((await ok.next(2000))?.type).toBe('hello');
    ok.ws.close();
    await http().patch(`/staff/${created.body.id}`).set(bearer(owner.accessToken)).send({ status: 'disabled' }).expect(200);
    const c = await authed(token);
    expect(await c.closed).toBe(4401);
  });

  it('a replayed batch produces no second nudge', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    const c = await authed(t.accessToken);
    await c.next(2000);
    const batch = [cmd('student.create', { id: randomUUID(), cardCode: 'ABCD2345', name: 'Omar' })];
    const first = await postCommands(app, t.accessToken, batch);
    expect(first.body.results[0].status).toBe('applied');
    expect((await c.next(2000))?.type).toBe('changes');
    const again = await postCommands(app, t.accessToken, batch);
    expect(again.body.results[0]).toMatchObject({ replayed: true });
    expect(await c.next(500)).toBeNull();
  });

  it('an oversized frame is refused (1009) before auth', async () => {
    const c = connect();
    await c.opened;
    c.ws.send('x'.repeat(10_000));
    expect(await c.closed).toBe(1009);
  });

  it('a user who must still change their password is refused', async () => {
    const owner = await signupTeacher(app, 'a@mail.com');
    const created = await http()
      .post('/staff')
      .set(bearer(owner.accessToken))
      .send({ email: 'asst@mail.com', displayName: 'A', role: 'assistant', permissions: ['view_groups'] });
    const l = await http().post('/auth/login').send({ email: 'asst@mail.com', password: created.body.initialPassword });
    expect(l.status).toBe(200);
    const c = await authed(l.body.accessToken);
    expect(await c.closed).toBe(4401);
  });

  it('the socket is closed 4401 when the access token expires', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    const token = sign({ sub: t.userId, tid: t.tenantId, role: 'owner', perms: [] }, loadEnv().JWT_SECRET, {
      algorithm: 'HS256',
      expiresIn: 2,
    });
    const c = await authed(token);
    expect((await c.next(1500))?.type).toBe('hello');
    const started = Date.now();
    expect(await c.closed).toBe(4401);
    expect(Date.now() - started).toBeLessThan(3500);
  });

  /** Timers under test: a dedicated app with a short auth timeout and heartbeat. */
  describe('timers (dedicated app: 200 ms auth timeout, 150 ms heartbeat)', () => {
    let fastApp: INestApplication;
    let fastPort: number;

    beforeAll(async () => {
      ({ app: fastApp } = await createTestApp(tdb, {
        overrides: [
          { token: SYNC_WS_AUTH_TIMEOUT_MS, value: 200 },
          { token: SYNC_WS_HEARTBEAT_MS, value: 150 },
        ],
      }));
      await fastApp.listen(0);
      fastPort = (fastApp.getHttpServer().address() as AddressInfo).port;
    }, 120_000);
    afterAll(async () => {
      await fastApp?.close();
    }, 120_000);

    it('a socket that never sends the auth frame is closed 4401 by the auth timer', async () => {
      const silent = connect({ port: fastPort });
      await silent.opened;
      const started = Date.now();
      expect(await silent.closed).toBe(4401);
      expect(Date.now() - started).toBeLessThan(1500);
    });

    it('pings an authenticated socket; one that answers stays open', async () => {
      const t = await signupTeacher(app, 'a@mail.com');
      const c = await authed(t.accessToken, { port: fastPort });
      expect((await c.next(2000))?.type).toBe('hello');
      let pings = 0;
      c.ws.on('ping', () => pings++);
      await new Promise((r) => setTimeout(r, 800));
      expect(pings).toBeGreaterThanOrEqual(3);
      expect(c.ws.readyState).toBe(WebSocket.OPEN);
      c.ws.close();
    });

    it('terminates a socket that stops answering pings', async () => {
      const t = await signupTeacher(app, 'a@mail.com');
      const c = connect({ port: fastPort, autoPong: false });
      // Answer pings until the hello arrives (on a loaded machine auth can outlast a 150 ms heartbeat), then go silent.
      let silent = false;
      c.ws.on('ping', (d) => {
        if (!silent) c.ws.pong(d);
      });
      await c.opened;
      c.ws.send(JSON.stringify({ type: 'auth', token: t.accessToken }));
      expect((await c.next(5000))?.type).toBe('hello');
      silent = true;
      const started = Date.now();
      expect(await c.closed).toBe(1006); // terminated: no close frame
      expect(Date.now() - started).toBeLessThan(1500);
    });
  });
});
