// @vitest-environment jsdom
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { cleanup, render } from '@testing-library/react';
import { renderToStaticMarkup } from 'react-dom/server';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { pageFixture } from './fixtures/public-page';

class Redirect extends Error {
  constructor(readonly to: string) {
    super(`redirect ${to}`);
  }
}
class NotFound extends Error {}

vi.mock('next/navigation', () => ({
  permanentRedirect: (to: string) => {
    throw new Redirect(to);
  },
  notFound: () => {
    throw new NotFound();
  },
}));
const serverGet = vi.fn();
vi.mock('@/lib/api-server', async () => {
  const { ApiError } = await import('@/lib/api');
  return { ApiError, serverGet: (...a: unknown[]) => serverGet(...a) };
});

const { TeacherPageView } = await import('@/components/teacher-page/TeacherPageView');
const { loadPublicPage, serializeJsonLd, teacherJsonLd } = await import('@/lib/public-page');
const pageModule = await import('@/app/[slug]/page');
const { ApiError } = await import('@/lib/api');

// Braces: a beforeEach that returns a function registers it as a teardown (it would call serverGet).
beforeEach(() => {
  serverGet.mockReset();
});
afterEach(cleanup);

describe('TeacherPageView', () => {
  it('renders the name, pills, bio and the register CTA', () => {
    const { container } = render(<TeacherPageView page={pageFixture()} />);
    expect(container.querySelector('h1')?.textContent).toBe('مستر سامي');
    expect(container.textContent).toContain('تالتة ثانوي');
    expect(container.textContent).toContain('فيزياء');
    expect(container.querySelector('a[href="/mr-sami/register"]')?.textContent).toContain('سجّل دلوقتي');
    expect(container.querySelector('a[href="/"]')).not.toBeNull();
    expect(container.textContent).toContain('صفحة على مدرِس');
  });

  it('the registration card speaks of a woman teacher in the feminine', () => {
    const man = render(<TeacherPageView page={pageFixture()} />);
    expect(man.container.textContent).toContain('املا الاستمارة وهيتواصل معاك يأكد المجموعة والميعاد.');
    cleanup();
    const woman = render(<TeacherPageView page={pageFixture({ honorific: 'miss', gender: 'female' })} />);
    expect(woman.container.textContent).toContain('املا الاستمارة وهتتواصل معاك تأكد المجموعة والميعاد.');
    expect(woman.container.textContent).not.toContain('هيتواصل');
  });

  it('the line above the name is «مدرس» for a man and «مدرسة» for a woman, in the page and in its JSON-LD', () => {
    const line = (page: Parameters<typeof TeacherPageView>[0]['page']) => {
      const { container } = render(<TeacherPageView page={page} />);
      const text = container.querySelector('h1')?.previousElementSibling?.textContent;
      cleanup();
      return text;
    };
    expect(line(pageFixture())).toBe('مدرس فيزياء');
    expect(line(pageFixture({ honorific: 'ustaza', gender: 'female' }))).toBe('مدرسة فيزياء');
    expect(teacherJsonLd(pageFixture({ honorific: 'ustaza', gender: 'female' }), 'https://mudarris.online')).toMatchObject({ name: 'أستاذة سامي', jobTitle: 'مدرسة فيزياء' });
  });

  it('with registrationOpen:false there is no register link', () => {
    const { container } = render(<TeacherPageView page={pageFixture({ registrationOpen: false })} />);
    expect(container.querySelector('a[href$="/register"]')).toBeNull();
    expect(container.textContent).not.toContain('سجّل دلوقتي');
  });

  it('with schedule: [] there is no schedule heading', () => {
    const { container } = render(<TeacherPageView page={pageFixture({ schedule: [] })} />);
    expect(container.textContent).not.toContain('مواعيد المجموعات');
    expect(container.querySelector('.md-tp-groups')).toBeNull();
  });

  it('renders schedule slots with a derived end time', () => {
    const { container } = render(<TeacherPageView page={pageFixture()} />);
    expect(container.textContent).toContain('مواعيد المجموعات');
    expect(container.textContent).toContain('السبت');
    expect(container.textContent).toContain('4:00 م – 5:30 م');
    expect(container.textContent).toContain('سنتر النور');
    expect(container.textContent).toContain('أونلاين');
  });

  it('the days that meet at one hour stand together; the grades are in their order', () => {
    const page = pageFixture();
    const [third, first] = page.schedule;
    const { container } = render(<TeacherPageView page={{ ...page, schedule: [{ ...third!, slots: [...third!.slots, { day: 'friday', time: '10:00', durationMinutes: 60 }] }, first!] }} />);
    expect(container.textContent).toContain('السبت والتلات4:00 م – 5:30 م');
    expect(container.textContent).toContain('الجمعة10:00 ص – 11:00 ص');
    expect([...container.querySelectorAll('.md-tp-grade')].map((h) => h.textContent)).toEqual(['أولى ثانوي', 'تالتة ثانوي']);
    cleanup();
    // One grade needs no name of its own.
    expect(render(<TeacherPageView page={{ ...page, schedule: [third!] }} />).container.querySelector('.md-tp-grade')).toBeNull();
  });

  it('a group leads to the form with itself chosen, unless it is full or registration is closed', () => {
    const links = (over: object) => {
      const { container } = render(<TeacherPageView page={pageFixture(over)} />);
      const hrefs = [...container.querySelectorAll('.md-tp-groups a')].map((a) => a.getAttribute('href'));
      const text = container.textContent;
      cleanup();
      return { hrefs, text };
    };
    const open = links({});
    expect(open.hrefs).toEqual(['/mr-sami/register?group=0192a6f0-0000-7000-8000-000000000001']);
    expect(open.text).toContain('مكتملة');
    expect(links({ registrationOpen: false }).hrefs).toEqual([]);
  });

  it('every page tells the parents what they can follow, and offers a teacher a page of his own', () => {
    const { container } = render(<TeacherPageView page={pageFixture()} />);
    expect(container.textContent).toContain('تابع ابنك من موبايلك');
    // The app is shown in the teacher's colour: there is a picture for each of them.
    expect(container.querySelector('.md-tp-phone img')?.getAttribute('src')).toBe('/app/family/blue.webp');
    for (const a of ['green', 'blue', 'cyan', 'violet', 'pink', 'orange', 'brown', 'navy', 'slate']) {
      expect(existsSync(join(__dirname, `../public/app/family/${a}.webp`)), a).toBe(true);
    }
    expect(container.querySelector('a[href="/signup"]')?.textContent).toBe('انت مدرس؟ اعمل صفحتك مجاناً');
  });

  it("contactPhone '01012345678' gives the wa.me and tel links", () => {
    const { container } = render(<TeacherPageView page={pageFixture()} />);
    expect(container.querySelector('a[href="https://wa.me/201012345678"]')).not.toBeNull();
    expect(container.querySelector('a[href="tel:01012345678"]')).not.toBeNull();
  });

  it('teacher links open in a new tab with rel="me noopener"', () => {
    const { container } = render(<TeacherPageView page={pageFixture()} />);
    const fb = container.querySelector('a[href="https://facebook.com/mr.sami"]');
    expect(fb?.getAttribute('rel')).toBe('me noopener');
    expect(fb?.getAttribute('target')).toBe('_blank');
    expect(fb?.textContent).toContain('فيسبوك');
  });

  it('drops a link that is not http(s)', () => {
    const { container } = render(<TeacherPageView page={pageFixture({ links: [{ platform: 'website', url: 'javascript:alert(1)' }] })} />);
    expect(container.querySelector('a[href^="javascript:"]')).toBeNull();
  });

  it('an accent sets data-accent on <main>', () => {
    const { container } = render(<TeacherPageView page={pageFixture({ accent: 'pink' })} />);
    expect(container.querySelector('main')?.getAttribute('data-accent')).toBe('pink');
  });

  it('logo image, or a monogram fallback', () => {
    const withLogo = render(<TeacherPageView page={pageFixture()} />).container;
    expect(withLogo.querySelector('img[src="/api/public/t/mr-sami/media/logo?v=0123456789abcdef"]')).not.toBeNull();
    cleanup();
    const noLogo = render(<TeacherPageView page={pageFixture({ logoUrl: null, coverUrl: '/api/public/t/mr-sami/media/cover?v=1' })} />).container;
    expect(noLogo.querySelector('[data-monogram]')?.textContent).toBe('س');
    expect(noLogo.querySelector('img[src="/api/public/t/mr-sami/media/cover?v=1"]')).not.toBeNull();
  });

  it('no element has inline style colours', () => {
    const { container } = render(<TeacherPageView page={pageFixture()} />);
    for (const el of container.querySelectorAll('[style]')) {
      expect(el.getAttribute('style') ?? '').not.toMatch(/colou?r|background|fill|stroke|border/i);
    }
  });

  it('preview: links are inert', () => {
    const { container } = render(<TeacherPageView page={pageFixture()} preview />);
    expect(container.querySelectorAll('a[href]')).toHaveLength(0);
    expect(container.textContent).toContain('سجّل دلوقتي');
  });
});

describe('JSON-LD', () => {
  it('serializeJsonLd escapes <, >, &, U+2028 and U+2029', () => {
    const out = serializeJsonLd({ a: '</script><b>&\u2028\u2029' });
    expect(out).not.toMatch(/[<>&\u2028\u2029]/);
    expect(out).toContain('\\u003c/script\\u003e');
    expect(JSON.parse(out)).toEqual({ a: '</script><b>&\u2028\u2029' });
  });

  it('teacherJsonLd builds a schema.org Person', () => {
    const ld = teacherJsonLd(pageFixture(), 'https://mudarris.online');
    expect(ld).toEqual({
      '@context': 'https://schema.org',
      '@type': 'Person',
      name: 'مستر سامي',
      jobTitle: 'مدرس فيزياء',
      url: 'https://mudarris.online/mr-sami',
      image: 'https://mudarris.online/api/public/t/mr-sami/media/logo?v=0123456789abcdef',
      sameAs: ['https://facebook.com/mr.sami', 'https://youtube.com/@mrsami'],
    });
  });

  it('a teacher name containing </script><script> cannot break out of the page', async () => {
    serverGet.mockResolvedValue(pageFixture({ displayName: 'x</script><script>alert(1)</script><img src=x onerror=alert(2)>' }));
    const el = await pageModule.default({ params: Promise.resolve({ slug: 'mr-sami' }) });
    const html = renderToStaticMarkup(el);
    const ld = /<script type="application\/ld\+json">([\s\S]*?)<\/script>/.exec(html);
    expect(ld).not.toBeNull();
    expect(ld![1]).not.toContain('<');
    expect(JSON.parse(ld![1]).name).toBe('مستر x</script><script>alert(1)</script><img src=x onerror=alert(2)>');
    expect(html.match(/<script/g)).toHaveLength(1);
    expect(html).not.toContain('<img src=x');
  });
});

describe('loadPublicPage', () => {
  it('uppercase slug -> permanent redirect to lowercase, without an API call', async () => {
    await expect(loadPublicPage('Mr-Sami')).rejects.toEqual(new Redirect('/mr-sami'));
    expect(serverGet).not.toHaveBeenCalled();
  });

  it('a slug failing the format -> 404 without an API call', async () => {
    for (const s of ['a', '%D8%A7%D8%A8', 'سامي', '-abc', 'x'.repeat(40), 'a_b']) {
      await expect(loadPublicPage(s)).rejects.toBeInstanceOf(NotFound);
    }
    expect(serverGet).not.toHaveBeenCalled();
  });

  it('reads the API with ISR revalidate and the teacher tag', async () => {
    serverGet.mockResolvedValue(pageFixture());
    await expect(loadPublicPage('mr-sami')).resolves.toMatchObject({ slug: 'mr-sami' });
    expect(serverGet).toHaveBeenCalledWith('/public/t/mr-sami', { revalidate: 60, tags: ['teacher:mr-sami'] });
  });

  it('moved -> permanent redirect to the new slug', async () => {
    serverGet.mockResolvedValue({ kind: 'moved', slug: 'mr-sami' });
    await expect(loadPublicPage('old-sami')).rejects.toEqual(new Redirect('/mr-sami'));
  });

  it('the /register sub-page keeps its suffix on both redirects', async () => {
    await expect(loadPublicPage('Mr-Sami', '/register')).rejects.toEqual(new Redirect('/mr-sami/register'));
    serverGet.mockResolvedValue({ kind: 'moved', slug: 'mr-sami' });
    await expect(loadPublicPage('old-sami', '/register')).rejects.toEqual(new Redirect('/mr-sami/register'));
  });

  it('moved to a slug failing the format -> 404 (never an open redirect)', async () => {
    serverGet.mockResolvedValue({ kind: 'moved', slug: '/evil.example' });
    await expect(loadPublicPage('old-sami')).rejects.toBeInstanceOf(NotFound);
  });

  it('API 404 -> notFound', async () => {
    const outcome = (p: Promise<unknown>) => p.then(() => null, (e: unknown) => e);
    serverGet.mockImplementation(async () => {
      throw new ApiError(404, 'not_found', 'Not found');
    });
    expect(await outcome(loadPublicPage('nope-x'))).toBeInstanceOf(NotFound);
  });

  it('other API errors propagate', async () => {
    const outcome = (p: Promise<unknown>) => p.then(() => null, (e: unknown) => e);
    serverGet.mockImplementation(async () => {
      throw new ApiError(503, 'http_503', 'down');
    });
    const err = await outcome(loadPublicPage('down-x'));
    expect(err instanceof NotFound).toBe(false);
    expect((err as { status?: number }).status).toBe(503);
  });
});

describe('[slug] page module', () => {
  it('route segment config', () => {
    expect(pageModule.revalidate).toBe(60);
    expect(pageModule.dynamicParams).toBe(true);
    expect(pageModule.generateStaticParams()).toEqual([]);
  });

  it('generateMetadata: title, description, og image with ?v=, canonical', async () => {
    serverGet.mockResolvedValue(pageFixture());
    const md = await pageModule.generateMetadata({ params: Promise.resolve({ slug: 'mr-sami' }) });
    expect(md.title).toBe('مستر سامي');
    expect(md.description).toBe('الفيزيا مش حفظ… الفيزيا فهم.');
    expect(md.alternates?.canonical).toBe('/mr-sami');
    const images = md.openGraph?.images as string[];
    expect(images[0]).toMatch(/^\/og\/mr-sami\?v=[0-9a-f]{8}$/);
  });

  it('generateMetadata: description falls back to subjects — grades', async () => {
    serverGet.mockResolvedValue(pageFixture({ slogan: null }));
    const md = await pageModule.generateMetadata({ params: Promise.resolve({ slug: 'mr-sami' }) });
    expect(md.description).toBe('فيزياء — أولى ثانوي، تالتة ثانوي');
  });
});
