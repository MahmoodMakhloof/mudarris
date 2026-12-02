import { afterEach, describe, expect, it, vi } from 'vitest';
import { ApiError, serverGet } from '../src/lib/api-server';

afterEach(() => {
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
});

describe('serverGet', () => {
  it('reads from API_INTERNAL_URL with the Next cache options', async () => {
    vi.stubEnv('API_INTERNAL_URL', 'http://api.internal:3000/');
    const f = vi.fn(async (_u: string, _i?: RequestInit) => Response.json({ slug: 'ahmed' }));
    vi.stubGlobal('fetch', f);
    expect(await serverGet('/public/t/ahmed', { revalidate: 60, tags: ['teacher:ahmed'] })).toEqual({ slug: 'ahmed' });
    const [url, init] = f.mock.calls[0];
    expect(url).toBe('http://api.internal:3000/public/t/ahmed');
    expect((init as { next?: unknown }).next).toEqual({ revalidate: 60, tags: ['teacher:ahmed'] });
  });

  it('maps API errors to ApiError', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => Response.json({ error: { code: 'not_found', message: 'no' } }, { status: 404 })));
    const err = (await serverGet('/public/t/nobody').catch((e: unknown) => e)) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect([err.status, err.code]).toEqual([404, 'not_found']);
  });
});
