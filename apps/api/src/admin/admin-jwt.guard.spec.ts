import { ExecutionContext, HttpException } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import { AdminJwtGuard } from './admin-jwt.guard';

const STAFF_SECRET = 's'.repeat(40);
const ADMIN_SECRET = 'a'.repeat(40);
const ADMIN_ID = '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b';
const SID = '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c';

const ctxWith = (authorization?: string) => {
  const req: { headers: Record<string, string | undefined>; admin?: unknown } = { headers: { authorization } };
  const ctx = { switchToHttp: () => ({ getRequest: () => req }) } as unknown as ExecutionContext;
  return { ctx, req };
};

const expect401 = async (p: Promise<unknown>) => {
  const e = await p.then(
    () => undefined,
    (err: unknown) => err,
  );
  expect(e).toBeInstanceOf(HttpException);
  expect((e as HttpException).getStatus()).toBe(401);
};

describe('AdminJwtGuard', () => {
  let active: { id: string; email: string } | undefined;
  const lookups: string[] = [];
  const admins = {
    findActiveAdmin: async (id: string, sid: string) => {
      lookups.push(`${id}/${sid}`);
      return active && active.id === id && sid === SID ? active : undefined;
    },
  };
  const guard = new AdminJwtGuard({ ADMIN_JWT_SECRET: ADMIN_SECRET }, admins as never);

  beforeEach(() => {
    active = { id: ADMIN_ID, email: 'root@mudarris.online' };
    lookups.length = 0;
  });

  it('accepts an admin token of an active admin and sets req.admin', async () => {
    const token = sign({ sub: ADMIN_ID, sid: SID, typ: 'admin' }, ADMIN_SECRET, { algorithm: 'HS256', expiresIn: 600 });
    const { ctx, req } = ctxWith(`Bearer ${token}`);
    await expect(guard.canActivate(ctx)).resolves.toBe(true);
    expect(req.admin).toEqual({ id: ADMIN_ID, email: 'root@mudarris.online' });
  });

  it('rejects a staff access token (staff secret, staff claims) with 401', async () => {
    const staff = sign({ sub: ADMIN_ID, tid: ADMIN_ID, role: 'owner', perms: [] }, STAFF_SECRET, {
      algorithm: 'HS256',
      expiresIn: 900,
    });
    await expect401(guard.canActivate(ctxWith(`Bearer ${staff}`).ctx));
    expect(lookups).toEqual([]);
  });

  it('rejects staff-shaped claims even when signed with the admin secret (no typ)', async () => {
    const t = sign({ sub: ADMIN_ID, tid: ADMIN_ID, role: 'owner', perms: [] }, ADMIN_SECRET, { algorithm: 'HS256' });
    await expect401(guard.canActivate(ctxWith(`Bearer ${t}`).ctx));
    expect(lookups).toEqual([]);
  });

  it('rejects a wrong typ, a missing header, an expired token and alg none', async () => {
    const wrongTyp = sign({ sub: ADMIN_ID, typ: 'staff' }, ADMIN_SECRET, { algorithm: 'HS256' });
    await expect401(guard.canActivate(ctxWith(`Bearer ${wrongTyp}`).ctx));
    await expect401(guard.canActivate(ctxWith().ctx));
    await expect401(guard.canActivate(ctxWith('Basic abc').ctx));
    const expired = sign({ sub: ADMIN_ID, sid: SID, typ: 'admin', exp: Math.floor(Date.now() / 1000) - 10 }, ADMIN_SECRET, {
      algorithm: 'HS256',
    });
    await expect401(guard.canActivate(ctxWith(`Bearer ${expired}`).ctx));
    const none = sign({ sub: ADMIN_ID, sid: SID, typ: 'admin' }, '', { algorithm: 'none' });
    await expect401(guard.canActivate(ctxWith(`Bearer ${none}`).ctx));
    expect(lookups).toEqual([]);
  });

  it('rejects an admin token without a uuid sid (no DB lookup)', async () => {
    for (const claims of [{ sub: ADMIN_ID, typ: 'admin' }, { sub: ADMIN_ID, sid: 'x', typ: 'admin' }]) {
      const t = sign(claims, ADMIN_SECRET, { algorithm: 'HS256', expiresIn: 600 });
      await expect401(guard.canActivate(ctxWith(`Bearer ${t}`).ctx));
    }
    expect(lookups).toEqual([]);
  });

  it('rejects a valid admin token of a disabled or deleted admin', async () => {
    active = undefined;
    const token = sign({ sub: ADMIN_ID, sid: SID, typ: 'admin' }, ADMIN_SECRET, { algorithm: 'HS256', expiresIn: 600 });
    await expect401(guard.canActivate(ctxWith(`Bearer ${token}`).ctx));
    expect(lookups).toEqual([`${ADMIN_ID}/${SID}`]);
  });
});
