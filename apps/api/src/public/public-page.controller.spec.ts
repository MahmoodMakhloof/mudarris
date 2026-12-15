import { PublicPageController } from './public-page.controller';

function make() {
  const hit = jest.fn().mockResolvedValue(false);
  const pages = { page: jest.fn().mockResolvedValue({ kind: 'page' }) };
  const c = new PublicPageController({} as never, {} as never, { hit } as never, pages as never);
  return { c, hit };
}

describe('PublicPageController page limiter', () => {
  it('does not limit internal requests without X-Forwarded-For', async () => {
    const { c, hit } = make();
    for (let i = 0; i < 301; i++) await c.page('abc', { ip: '172.18.0.5', headers: {} });
    expect(hit).not.toHaveBeenCalled();
  });

  it('still limits requests carrying X-Forwarded-For', async () => {
    const { c, hit } = make();
    await c.page('abc', { ip: '172.18.0.2', headers: { 'x-forwarded-for': '1.2.3.4' } });
    expect(hit).toHaveBeenCalledTimes(1);
    hit.mockResolvedValue(true);
    await expect(c.page('abc', { ip: '172.18.0.2', headers: { 'x-forwarded-for': '1.2.3.4' } })).rejects.toBeDefined();
  });
});
