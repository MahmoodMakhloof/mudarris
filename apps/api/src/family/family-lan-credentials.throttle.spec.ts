import type { ExecutionContext } from '@nestjs/common';
import type { RateLimiter } from '../rate-limit/rate-limiter';
import { FamilyLanCredentialsThrottleGuard } from './family-lan-credentials.throttle';

const ctx = (family?: object) => ({ switchToHttp: () => ({ getRequest: () => ({ family }) }) }) as unknown as ExecutionContext;

describe('FamilyLanCredentialsThrottleGuard', () => {
  it('counts 10/min per device and answers the standard 429 envelope when blocked', async () => {
    const hit = jest.fn().mockResolvedValueOnce(false).mockResolvedValueOnce(true);
    const g = new FamilyLanCredentialsThrottleGuard({ hit } as unknown as RateLimiter);
    await expect(g.canActivate(ctx({ deviceId: 'd1' }))).resolves.toBe(true);
    expect(hit).toHaveBeenCalledWith('family:lan:d1', 10, 60_000);
    await expect(g.canActivate(ctx({ deviceId: 'd1' }))).rejects.toMatchObject({ status: 429, response: { code: 'rate_limited', message: 'Too many requests' } });
  });

  it('fails closed with 401 without a family context', async () => {
    const g = new FamilyLanCredentialsThrottleGuard({ hit: jest.fn() } as unknown as RateLimiter);
    await expect(g.canActivate(ctx())).rejects.toMatchObject({ status: 401 });
  });
});
