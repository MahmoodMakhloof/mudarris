import type { ExecutionContext } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { AdminAnyGuard } from './admin-any.guard';
import type { AdminJwtGuard } from './admin-jwt.guard';
import { AdminGuard } from './admin.guard';

const TOKEN = 'a'.repeat(40);
const ctx = (authorization?: string) =>
  ({ switchToHttp: () => ({ getRequest: () => ({ headers: authorization ? { authorization } : {} }) }) }) as unknown as ExecutionContext;

describe('AdminAnyGuard', () => {
  const session = { canActivate: jest.fn() };
  const guard = (token?: string) => new AdminAnyGuard(new AdminGuard({ ADMIN_API_TOKEN: token }), session as unknown as AdminJwtGuard);
  beforeEach(() => session.canActivate.mockReset());

  it('the shared token is enough, and never reaches the session guard', async () => {
    expect(await guard(TOKEN).canActivate(ctx(`Bearer ${TOKEN}`))).toBe(true);
    expect(session.canActivate).not.toHaveBeenCalled();
  });
  it('anything else is decided by the admin session, shared token set or not', async () => {
    session.canActivate.mockResolvedValue(true);
    expect(await guard(TOKEN).canActivate(ctx('Bearer a.session.token'))).toBe(true);
    expect(await guard(undefined).canActivate(ctx('Bearer a.session.token'))).toBe(true);
    session.canActivate.mockRejectedValue(apiError(401, 'unauthorized'));
    for (const h of [undefined, 'Bearer nope', 'Bearer ']) await expect(guard(undefined).canActivate(ctx(h))).rejects.toMatchObject({ status: 401 });
  });
});
