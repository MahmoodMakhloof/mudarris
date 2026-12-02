import { afterEach, describe, expect, it, vi } from 'vitest';
import { GET, demoSlug } from '../src/app/web-api/demo/route';

afterEach(() => vi.unstubAllEnvs());

describe('/web-api/demo (runtime DEMO_SLUG)', () => {
  it('validates and lowercases the slug', () => {
    expect(demoSlug(' Mr-Demo ')).toBe('mr-demo');
    for (const bad of [undefined, '', 'a', 'x_y', 'admin/../x', '-ab']) expect(demoSlug(bad)).toBeNull();
  });
  it('reads process.env at request time', async () => {
    vi.stubEnv('DEMO_SLUG', 'mr-demo');
    expect(await GET().json()).toEqual({ slug: 'mr-demo' });
    vi.stubEnv('DEMO_SLUG', '');
    expect(await GET().json()).toEqual({ slug: null });
  });
});
