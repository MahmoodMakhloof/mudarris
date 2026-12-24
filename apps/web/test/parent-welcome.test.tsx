// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ParentWelcome, codeFromHash } from '@/app/(auth)/parent/parent-welcome';

const CODE = '7K3M-9PQ2-XYZA';
const TEXT = 'بصفتي ولي أمر الطالب، أوافق على أن يحتفظ المدرس ببيانات الطالب.';
const BUILD = { version: '1.0.0', file: 'mudarris-family-1.0.0.apk', sha256: 'a'.repeat(64), bytes: 17_825_792, updatedAt: '2026-12-24T00:00:00.000Z' };
const none = { version: 3, text: TEXT, status: 'none', at: null, guardianName: null };
const welcome = (over: object = {}) => ({
  scope: 'parent',
  student: { name: 'عمر طارق' },
  teacher: { displayName: 'سامي عادل', honorific: 'mister', gender: 'male' },
  consent: none,
  ...over,
});

type Reply = { status?: number; body: unknown };
let calls: { url: string; body: unknown }[];
/** Answers per address, in order; the last one repeats. */
function api(answers: Record<string, Reply[]>) {
  calls = [];
  const at: Record<string, number> = {};
  vi.stubGlobal(
    'fetch',
    vi.fn(async (url: string, init?: RequestInit) => {
      const key = Object.keys(answers).find((k) => url.endsWith(k));
      if (!key) return new Response(null, { status: 404 });
      calls.push({ url: key, body: init?.body ? JSON.parse(init.body as string) : null });
      const list = answers[key]!;
      const r = list[Math.min((at[key] = (at[key] ?? -1) + 1), list.length - 1)]!;
      return new Response(JSON.stringify(r.body), { status: r.status ?? 200, headers: { 'content-type': 'application/json' } });
    }),
  );
}
const refusal = (status: number, code: string): Reply => ({ status, body: { error: { code, message: 'x' } } });
const open = async (hash: string) => {
  window.location.hash = hash;
  await act(async () => void render(<ParentWelcome />));
};
const agree = () => fireEvent.click(screen.getByRole('checkbox'));
const send = () => act(async () => fireEvent.click(screen.getByRole('button', { name: 'موافق' })));

beforeEach(() => {
  window.location.hash = '';
});
afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

it('takes only what a code is made of from the address', () => {
  expect(codeFromHash('#7k3m-9pq2-xyza')).toBe(CODE);
  expect(codeFromHash('#code=7K3M%209PQ2%20XYZA')).toBe('7K3M 9PQ2 XYZA');
  expect(codeFromHash('')).toBe('');
  expect(codeFromHash('#<script>alert(1)</script>')).toBe('');
  expect(codeFromHash('#%E0%A4%A')).toBe('');
});

describe('the link in the WhatsApp message', () => {
  it('says whose child it is, takes the consent once, and gives the app with the code', async () => {
    api({
      '/public/family/welcome': [{ body: welcome() }],
      '/public/family/consent': [{ body: { status: 'given', at: '2026-12-24T05:00:00.000Z', guardianName: 'طارق حسن' } }],
      '/downloads/manifest.json': [{ body: { family: BUILD } }],
    });
    await open(`#${CODE}`);
    expect(calls[0]).toEqual({ url: '/public/family/welcome', body: { code: CODE } });
    expect(screen.getByRole('heading', { name: 'متابعة عمر طارق' })).toBeTruthy();
    expect(screen.getByRole('region', { name: 'نص الموافقة' }).textContent).toBe(TEXT);
    expect(screen.getByRole('link', { name: /تحميل التطبيق/ }).getAttribute('href')).toBe('/downloads/mudarris-family-1.0.0.apk');
    expect(screen.getByTestId('code').textContent).toBe(CODE);

    await send();
    expect(screen.getAllByRole('alert').map((e) => e.textContent)).toEqual(['اكتب اسم ولي الأمر', 'لازم ولي الأمر يوافق الأول']);
    fireEvent.change(screen.getByLabelText('اسم ولي الأمر'), { target: { value: ' طارق حسن ' } });
    agree();
    await send();
    expect(calls.at(-1)).toEqual({ url: '/public/family/consent', body: { code: CODE, version: 3, guardianName: 'طارق حسن' } });
    expect(screen.getByText(/موافقة ولي الأمر متسجلة من 24 ديسمبر 2026/)).toBeTruthy();
    expect(screen.queryByRole('checkbox')).toBeNull();
    // The app is still there for him.
    expect(screen.getByRole('link', { name: /تحميل التطبيق/ })).toBeTruthy();
  });

  it('asks nothing of who agreed already, nor while nobody is asked', async () => {
    api({ '/public/family/welcome': [{ body: welcome({ consent: { ...none, status: 'given', at: '2026-12-01T10:00:00.000Z', guardianName: 'طارق حسن' } }) }] });
    await open(`#${CODE}`);
    expect(screen.queryByRole('checkbox')).toBeNull();
    expect(screen.getByText(/متسجلة من/)).toBeTruthy();
    cleanup();
    api({ '/public/family/welcome': [{ body: welcome({ consent: null }) }] });
    await open(`#${CODE}`);
    expect(screen.queryByText(/موافقة/)).toBeNull();
    expect(screen.getByText('التطبيق هينزل هنا قريباً.')).toBeTruthy();
  });

  it('a text that changed meanwhile is read again before anybody agrees to it', async () => {
    api({
      '/public/family/welcome': [{ body: welcome() }, { body: welcome({ consent: { ...none, version: 4, text: `${TEXT} نص جديد.` } }) }],
      '/public/family/consent': [refusal(409, 'consent_changed'), { body: { status: 'given', at: null, guardianName: 'طارق حسن' } }],
    });
    await open(`#${CODE}`);
    fireEvent.change(screen.getByLabelText('اسم ولي الأمر'), { target: { value: 'طارق حسن' } });
    agree();
    await send();
    expect(screen.getByText('النص اتغيّر. اقراه تاني ووافق عليه.')).toBeTruthy();
    expect(screen.getByRole('region', { name: 'نص الموافقة' }).textContent).toContain('نص جديد');
    expect((screen.getByRole('checkbox') as HTMLInputElement).checked).toBe(false);
    agree();
    await send();
    expect(calls.at(-1)!.body).toEqual({ code: CODE, version: 4, guardianName: 'طارق حسن' });
  });

  it('a wrong or missing code is typed again on the page', async () => {
    api({ '/public/family/welcome': [refusal(404, 'invalid_code'), { body: welcome({ scope: 'student', consent: null }) }] });
    await open('#AAAA-BBBB-CCCC');
    expect(screen.getByRole('alert').textContent).toContain('الكود ده مش شغال');
    fireEvent.change(screen.getByLabelText('الكود'), { target: { value: '7k3m-9pq2-xyza' } });
    await act(async () => fireEvent.click(screen.getByRole('button', { name: 'متابعة' })));
    expect(calls.at(-1)!.body).toEqual({ code: CODE });
    // The student's own code: his name, and nothing a guardian has to say.
    expect(screen.getByRole('heading', { name: 'أهلاً عمر طارق' })).toBeTruthy();
    expect(window.location.hash).toBe(`#${CODE}`);
  });

  it('an iPhone is told the truth: there is no app for it yet', async () => {
    vi.spyOn(navigator, 'userAgent', 'get').mockReturnValue('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)');
    api({ '/public/family/welcome': [{ body: welcome({ consent: null }) }], '/downloads/manifest.json': [{ body: { family: BUILD } }] });
    await open(`#${CODE}`);
    expect(screen.getByRole('heading', { name: 'على الآيفون' })).toBeTruthy();
    expect(screen.queryByRole('link', { name: /تحميل/ })).toBeNull();
  });
});
