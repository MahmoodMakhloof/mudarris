import { afterEach, describe, expect, it, vi } from 'vitest';
import { fallbackContact, readableNumber } from '@/content/contact';

vi.mock('server-only', () => ({}));
const serverGet = vi.fn();
vi.mock('@/lib/api-server', () => ({ serverGet: (...a: unknown[]) => serverGet(...a) }));
const { siteContact } = await import('@/lib/site-contact');

afterEach(() => serverGet.mockReset());

describe('«كلّمنا»', () => {
  it('shows what the admin set, a minute old at most; the mail of the site when the API is down', async () => {
    serverGet.mockResolvedValueOnce({ whatsapp: '201012345678', email: 'help@mudarris.online' });
    expect(await siteContact()).toEqual({ whatsapp: '201012345678', email: 'help@mudarris.online' });
    expect(serverGet).toHaveBeenCalledWith('/public/contact', { revalidate: 60 });
    serverGet.mockRejectedValueOnce(new Error('down'));
    expect(await siteContact()).toEqual(fallbackContact);
  });

  it('writes a number as people read it', () => {
    expect(readableNumber('201012345678')).toBe('+20 101 234 5678');
    expect(readableNumber('966501234567')).toBe('+966501234567');
  });
});
