import { afterEach, describe, expect, it, vi } from 'vitest';

vi.mock('next/server', () => ({ connection: async () => undefined }));
const serverGet = vi.fn();
vi.mock('@/lib/api-server', () => ({ serverGet: (...a: unknown[]) => serverGet(...a) }));

const { default: sitemap } = await import('@/app/sitemap');

afterEach(() => {
  serverGet.mockReset();
  vi.unstubAllEnvs();
});

describe('sitemap', () => {
  it('lists the marketing pages and every teacher page with lastModified', async () => {
    vi.stubEnv('SITE_URL', 'https://example.test');
    serverGet.mockResolvedValue({
      pages: [
        { slug: 'ahmed-physics', updatedAt: '2026-11-30T10:00:00.000Z' },
        { slug: 'Bad Slug', updatedAt: '2026-11-30T10:00:00.000Z' },
      ],
    });
    const entries = await sitemap();
    const urls = entries.map((e) => e.url);
    expect(urls).toEqual(
      expect.arrayContaining(['https://example.test/', 'https://example.test/pricing', 'https://example.test/download', 'https://example.test/contact', 'https://example.test/privacy', 'https://example.test/terms', 'https://example.test/features/attendance', 'https://example.test/features/family-app']),
    );
    expect(entries.find((e) => e.url === 'https://example.test/ahmed-physics')?.lastModified).toBe('2026-11-30T10:00:00.000Z');
    expect(urls.some((u) => u.includes('Bad'))).toBe(false);
    expect(serverGet).toHaveBeenCalledWith('/public/sitemap', { revalidate: 3600 });
  });

  it('falls back to the marketing pages when the API is down', async () => {
    serverGet.mockRejectedValue(new Error('down'));
    const entries = await sitemap();
    expect(entries).toHaveLength(12);
  });
});
