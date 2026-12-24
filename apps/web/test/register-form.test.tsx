// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { useImperativeHandle } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// Stand-in widget: records reset() calls (the real one needs Cloudflare).
const resets = vi.fn();
vi.mock('@/lib/turnstile', () => ({
  Turnstile: ({ siteKey, onToken, ref }: { siteKey: string; onToken: (t: string) => void; ref?: React.Ref<{ reset: () => void }> }) => {
    useImperativeHandle(ref, () => ({ reset: resets }), []);
    if (!siteKey) return null;
    return (
      <button type="button" onClick={() => onToken('cf-token')}>
        solve
      </button>
    );
  },
}));

const { RegisterForm } = await import('@/app/[slug]/register/register-form');

const FORM = {
  formToken: 'tok-1',
  gradeYears: ['1st_secondary', '3rd_secondary'],
  exemptionReasons: [{ key: 'orphan', label: 'يتيم' }],
  turnstileSiteKeyRequired: false,
  groups: [
    { id: 'g-sat', name: 'أ', subject: 'فيزياء', gradeYear: '3rd_secondary', isOnline: false, full: false, slots: [{ day: 'saturday', time: '16:00', durationMinutes: 90, location: 'سنتر النور' }, { day: 'tuesday', time: '16:00', durationMinutes: 90 }] },
    { id: 'g-sun', name: 'ب', subject: 'فيزياء', gradeYear: '3rd_secondary', isOnline: true, full: true, slots: [{ day: 'sunday', time: '18:00', durationMinutes: 60 }] },
    { id: 'g-first', name: 'ج', subject: 'فيزياء', gradeYear: '1st_secondary', isOnline: false, full: false, slots: [{ day: 'monday', time: '10:00', durationMinutes: 60 }] },
  ],
};

type Reply = { status: number; body?: unknown };
type Call = { url: string; method: string; at: number; body: Record<string, unknown> | null };

/** Mocked fetch: GETs of the form answer `forms` in order (last one repeats), POSTs answer `posts` in order. */
function api(posts: Reply[], forms: Reply[] = [{ status: 200, body: FORM }]) {
  const calls: Call[] = [];
  let g = 0;
  let p = 0;
  const json = (r: Reply) =>
    new Response(r.body === undefined ? null : JSON.stringify(r.body), {
      status: r.status,
      headers: r.body === undefined ? {} : { 'content-type': 'application/json' },
    });
  const f = vi.fn(async (url: string, init?: RequestInit) => {
    const method = (init?.method ?? 'GET').toUpperCase();
    calls.push({ url, method, at: Date.now(), body: init?.body ? JSON.parse(init.body as string) : null });
    if (method === 'GET') {
      const r = forms[Math.min(g, forms.length - 1)]!;
      g++;
      return json(r.status === 200 && r.body === FORM ? { status: 200, body: { ...FORM, formToken: `tok-${g}` } } : r);
    }
    const r = posts[Math.min(p, posts.length - 1)]!;
    p++;
    return json(r);
  });
  vi.stubGlobal('fetch', f);
  return {
    calls,
    gets: () => calls.filter((c) => c.method === 'GET'),
    posts: () => calls.filter((c) => c.method === 'POST'),
  };
}

const tick = (ms: number) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));
const teacher = { name: 'مستر سامي', gender: 'male' as const, whatsapp: '201099999999' };
const closed = <p>closed-view</p>;

async function mount(siteKey = '') {
  render(<RegisterForm slug="mr-sami" siteKey={siteKey} teacher={teacher} closed={closed} />);
  await tick(0);
}

function fill(over: Partial<Record<'name' | 'grade' | 'phone' | 'parentPhone' | 'area', string>> = {}) {
  const v = { name: 'يوسف أحمد محمد علي', grade: '3rd_secondary', phone: '', parentPhone: '01012345678', area: 'مدينة نصر', ...over };
  fireEvent.change(screen.getByLabelText('اسم الطالب رباعي'), { target: { value: v.name } });
  fireEvent.change(screen.getByLabelText('السنة الدراسية'), { target: { value: v.grade } });
  fireEvent.change(screen.getByLabelText('موبايل الطالب (اختياري)'), { target: { value: v.phone } });
  fireEvent.change(screen.getByLabelText('موبايل ولي الأمر'), { target: { value: v.parentPhone } });
  fireEvent.change(screen.getByLabelText('المنطقة'), { target: { value: v.area } });
}
const submit = () => fireEvent.click(screen.getByRole('button', { name: 'ابعت الطلب' }));

beforeEach(() => {
  vi.useFakeTimers();
  resets.mockClear();
});
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('RegisterForm', () => {
  it('fetches the form on mount and lists the offered grades and exemption reasons', async () => {
    const m = api([{ status: 202, body: { status: 'received' } }]);
    await mount();
    expect(m.gets().map((c) => c.url)).toEqual(['/api/public/t/mr-sami/registration-form']);
    const grade = screen.getByLabelText('السنة الدراسية') as HTMLSelectElement;
    expect([...grade.options].map((o) => o.textContent)).toEqual(['اختار السنة', 'أولى ثانوي', 'تالتة ثانوي']);
    const ex = screen.getByLabelText('ظروف خاصة (اختياري)') as HTMLSelectElement;
    expect([...ex.options].map((o) => o.textContent)).toEqual(['مفيش', 'يتيم']);
  });

  it('no exemption select when the teacher has no reasons', async () => {
    api([], [{ status: 200, body: { ...FORM, exemptionReasons: [] } }]);
    await mount();
    expect(screen.queryByLabelText('ظروف خاصة (اختياري)')).toBeNull();
  });

  describe('the group', () => {
    const groups = () => screen.queryAllByRole('radio') as HTMLInputElement[];

    afterEach(() => window.history.replaceState(null, '', '/'));

    it('is asked for only of his grade, with its times; a full one cannot be chosen', async () => {
      const m = api([{ status: 202, body: { status: 'received' } }]);
      await mount();
      expect(groups()).toHaveLength(0);
      fill();
      expect(groups().map((r) => [r.value, r.checked, r.disabled])).toEqual([['', true, false], ['g-sat', false, false], ['g-sun', false, true]]);
      const sat = screen.getByRole('group', { name: 'المجموعة اللي تناسبك' }).textContent;
      expect(sat).toContain('السبت والتلات 4:00 م – 5:30 م');
      expect(sat).toContain('أ، سنتر النور');
      expect(sat).toContain('مكتملة');
      fireEvent.click(groups()[1]!);
      submit();
      await tick(5000);
      expect(m.posts()[0]!.body).toMatchObject({ gradeYear: '3rd_secondary', groupId: 'g-sat' });
    });

    it('another grade forgets it', async () => {
      const m = api([{ status: 202, body: { status: 'received' } }]);
      await mount();
      fill();
      fireEvent.click(groups()[1]!);
      fireEvent.change(screen.getByLabelText('السنة الدراسية'), { target: { value: '1st_secondary' } });
      expect(groups().map((r) => r.value)).toEqual(['', 'g-first']);
      submit();
      await tick(5000);
      expect(m.posts()[0]!.body).toMatchObject({ gradeYear: '1st_secondary', groupId: null });
    });

    it('is chosen already, with its grade, when he came from its card on the page', async () => {
      window.history.replaceState(null, '', '/mr-sami/register?group=g-first');
      api([]);
      await mount();
      expect((screen.getByLabelText('السنة الدراسية') as HTMLSelectElement).value).toBe('1st_secondary');
      expect(groups().find((r) => r.checked)?.value).toBe('g-first');
      cleanup();
      // A full one, or one that is gone, chooses nothing.
      window.history.replaceState(null, '', '/mr-sami/register?group=g-sun');
      await mount();
      expect((screen.getByLabelText('السنة الدراسية') as HTMLSelectElement).value).toBe('');
    });

    it('an API that sends no groups leaves the form as it was', async () => {
      const { groups: _none, ...old } = FORM;
      void _none;
      api([], [{ status: 200, body: old }]);
      await mount();
      fill();
      expect(groups()).toHaveLength(0);
      expect(screen.getByRole('button', { name: 'ابعت الطلب' })).toBeTruthy();
    });
  });

  it('submit at t=1 s waits: the POST goes out at t >= 4.5 s after the token was issued, not before', async () => {
    const m = api([{ status: 202, body: { status: 'received' } }]);
    await mount();
    const issued = m.gets()[0]!.at;
    await tick(1000);
    fill();
    submit();
    await tick(3000);
    expect(m.posts()).toHaveLength(0);
    expect(screen.getByRole('button', { name: 'ابعت الطلب' }).getAttribute('aria-busy')).toBe('true');
    await tick(600);
    expect(m.posts()).toHaveLength(1);
    expect(m.posts()[0]!.at - issued).toBeGreaterThanOrEqual(4500);
    expect(m.posts()[0]!.url).toBe('/api/public/t/mr-sami/registrations');
    expect(screen.getByRole('status').textContent).toContain('وصلنا طلبك');
    expect(screen.getByRole('status').textContent).toContain('مستر سامي هيتواصل معاك يأكد المجموعة والميعاد على 01012345678.');
    // And he can write to the teacher himself.
    const wa = new URL(screen.getByText('ابعتله على واتساب').closest('a')!.href);
    expect(wa.pathname).toBe('/201099999999');
    expect(wa.searchParams.get('text')).toBe('أهلًا، سجّلت يوسف أحمد محمد علي من صفحتك.');
  });

  it('a formToken 400 refetches the form and resubmits once, >= 4.5 s after the new token; a second failure stops', async () => {
    const bad = { status: 400, body: { error: { code: 'validation_failed', message: 'formToken: invalid or expired' } } };
    const m = api([bad, bad, bad]);
    await mount();
    await tick(5000);
    fill();
    submit();
    await tick(0);
    expect(m.posts()).toHaveLength(1);
    await tick(10_000);
    expect(m.gets()).toHaveLength(2);
    expect(m.posts()).toHaveLength(2);
    expect(m.posts()[1]!.at - m.gets()[1]!.at).toBeGreaterThanOrEqual(4500);
    expect(m.posts()[1]!.body).toMatchObject({ formToken: 'tok-2' });
    await tick(20_000);
    expect(m.posts()).toHaveLength(2);
    expect(screen.getByText('حصلت مشكلة، جرّب تاني كمان شوية')).toBeTruthy();
  });

  it('sends the canonical parent phone for "+20 101 234 5678"', async () => {
    const m = api([{ status: 202, body: { status: 'received' } }]);
    await mount();
    fill({ parentPhone: '+20 101 234 5678' });
    submit();
    await tick(5000);
    expect(m.posts()[0]!.body).toMatchObject({ parentPhone: '01012345678' });
  });

  it('Arabic-Indic digits become Western canonical digits', async () => {
    const m = api([{ status: 202, body: { status: 'received' } }]);
    await mount();
    fill({ parentPhone: '٠١٠١٢٣٤٥٦٧٨', phone: '٠١١٢٣٤٥٦٧٨٩' });
    submit();
    await tick(5000);
    expect(m.posts()[0]!.body).toMatchObject({ parentPhone: '01012345678', phone: '01123456789' });
  });

  it('an empty optional phone is sent as null; the body carries only the API fields', async () => {
    const m = api([{ status: 202, body: { status: 'received' } }]);
    await mount();
    fill();
    submit();
    await tick(5000);
    expect(m.posts()[0]!.body).toEqual({
      name: 'يوسف أحمد محمد علي',
      gradeYear: '3rd_secondary',
      phone: null,
      parentPhone: '01012345678',
      areaName: 'مدينة نصر',
      exemptionReason: null,
      groupId: null,
      formToken: 'tok-1',
      website: '',
    });
  });

  it('client checks: a bad parent phone and a short name send nothing', async () => {
    const m = api([{ status: 202, body: { status: 'received' } }]);
    await mount();
    fill({ name: 'يوسف', parentPhone: '0101' });
    submit();
    await tick(5000);
    expect(m.posts()).toHaveLength(0);
    expect(screen.getByLabelText('موبايل ولي الأمر').getAttribute('aria-invalid')).toBe('true');
    expect(screen.getByLabelText('اسم الطالب رباعي').getAttribute('aria-invalid')).toBe('true');
  });

  it('validation_failed "parentPhone: …" puts the error on that field', async () => {
    api([{ status: 400, body: { error: { code: 'validation_failed', message: 'parentPhone: must be an Egyptian mobile number' } } }]);
    await mount();
    fill();
    submit();
    await tick(5000);
    const input = screen.getByLabelText('موبايل ولي الأمر');
    expect(input.getAttribute('aria-invalid')).toBe('true');
    expect(document.getElementById(input.getAttribute('aria-describedby')!.split(' ')[0]!)?.textContent).toBe('القيمة دي مش صحيحة');
    expect(resets).toHaveBeenCalledTimes(1);
  });

  it.each([
    [403, 'captcha_failed', 'اتأكد إنك مش روبوت وجرب تاني'],
    [422, 'too_many_pending', 'فيه طلبات كتير مستنية لنفس رقم ولي الأمر'],
    [429, 'rate_limited', 'محاولات كتير، جرّب بعد شوية'],
  ])('%i %s resets Turnstile and shows its message', async (status, code, text) => {
    const m = api([{ status, body: { error: { code, message: code } } }]);
    await mount('site-key');
    fill();
    fireEvent.click(screen.getByRole('button', { name: 'solve' }));
    submit();
    await tick(5000);
    expect(m.posts()[0]!.body).toMatchObject({ turnstileToken: 'cf-token' });
    expect(resets).toHaveBeenCalledTimes(1);
    expect(screen.getByText(text)).toBeTruthy();
  });

  it('a 404 on submit shows the closed view', async () => {
    api([{ status: 404, body: { error: { code: 'not_found', message: 'x' } } }]);
    await mount();
    fill();
    submit();
    await tick(5000);
    expect(screen.getByText('closed-view')).toBeTruthy();
  });

  it('a 404 on the form GET shows the closed view', async () => {
    api([], [{ status: 404, body: { error: { code: 'not_found', message: 'x' } } }]);
    await mount();
    expect(screen.getByText('closed-view')).toBeTruthy();
    expect(screen.queryByLabelText('اسم الطالب رباعي')).toBeNull();
  });

  describe('while guardians are asked', () => {
    const consent = { version: 2, text: 'أوافق على أن يحتفظ المدرس ببيانات الطالب.' };
    const form = (over: object = {}) => ({ status: 200, body: { ...FORM, consent, ...over } });
    const guardian = (v: string) => fireEvent.change(screen.getByLabelText('اسم ولي الأمر'), { target: { value: v } });

    it('nothing goes out without his name and his yes, and both go with the registration', async () => {
      const m = api([{ status: 202, body: { status: 'received' } }], [form()]);
      await mount();
      expect(screen.getByRole('region', { name: 'نص الموافقة' }).textContent).toBe(consent.text);
      await tick(5000);
      fill();
      submit();
      await tick(5000);
      expect(m.posts()).toHaveLength(0);
      expect(screen.getAllByRole('alert').map((e) => e.textContent)).toEqual(['اكتب اسم ولي الأمر', 'لازم ولي الأمر يوافق الأول']);
      guardian('  طارق   حسن ');
      fireEvent.click(screen.getByRole('checkbox'));
      submit();
      await tick(0);
      expect(m.posts()[0]!.body).toMatchObject({ guardianName: 'طارق حسن', consentVersion: 2 });
      // Another child is another yes; the guardian's name stays.
      fireEvent.click(screen.getByRole('button', { name: 'تسجيل طالب تاني' }));
      await tick(0);
      expect((screen.getByRole('checkbox') as HTMLInputElement).checked).toBe(false);
      expect((screen.getByLabelText('اسم ولي الأمر') as HTMLInputElement).value).toBe('  طارق   حسن ');
    });

    it('a text that changed since the form was opened is read again', async () => {
      const m = api(
        [{ status: 409, body: { error: { code: 'consent_changed', message: 'x' } } }, { status: 202, body: { status: 'received' } }],
        [form(), form({ consent: { version: 3, text: 'نص جديد للموافقة.' } })],
      );
      await mount();
      await tick(5000);
      fill();
      guardian('طارق حسن');
      fireEvent.click(screen.getByRole('checkbox'));
      submit();
      await tick(0);
      expect(screen.getByRole('alert').textContent).toBe('النص اتغيّر. اقراه تاني ووافق عليه.');
      expect(screen.getByRole('region', { name: 'نص الموافقة' }).textContent).toBe('نص جديد للموافقة.');
      expect((screen.getByRole('checkbox') as HTMLInputElement).checked).toBe(false);
      fireEvent.click(screen.getByRole('checkbox'));
      submit();
      await tick(5000);
      expect(m.posts()[1]!.body).toMatchObject({ consentVersion: 3 });
      expect(screen.getByText(/وصلنا طلبك/)).toBeTruthy();
    });
  });

  it('«تسجيل طالب تاني» fetches a new token', async () => {
    const m = api([{ status: 202, body: { status: 'received' } }]);
    await mount();
    fill();
    submit();
    await tick(5000);
    fireEvent.click(screen.getByRole('button', { name: 'تسجيل طالب تاني' }));
    await tick(0);
    expect(m.gets()).toHaveLength(2);
    expect((screen.getByLabelText('اسم الطالب رباعي') as HTMLInputElement).value).toBe('');
  });

  it('the honeypot is not focusable and is hidden from the accessible tree', async () => {
    api([]);
    await mount();
    const hp = document.querySelector('input[name="website"]') as HTMLInputElement;
    expect(hp.tabIndex).toBe(-1);
    expect(hp.getAttribute('aria-hidden')).toBe('true');
    expect(hp.getAttribute('autocomplete')).toBe('off');
    expect(hp.closest('[aria-hidden="true"]')).not.toBeNull();
    expect(screen.queryByRole('textbox', { name: /website/i })).toBeNull();
  });
});
