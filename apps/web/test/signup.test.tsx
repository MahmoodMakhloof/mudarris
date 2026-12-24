// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { useImperativeHandle } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const push = vi.fn();
vi.mock('next/navigation', () => ({ useRouter: () => ({ push, replace: push }) }));

// Stand-in widget: issues a token on mount and records reset() calls (the real one needs Cloudflare).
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

const { SignupForm } = await import('@/app/(auth)/signup/signup-form');

function reply(status: number, body?: unknown) {
  const f = vi.fn(async (_url: string, _init?: RequestInit) =>
    new Response(body === undefined ? null : JSON.stringify(body), {
      status,
      headers: body === undefined ? {} : { 'content-type': 'application/json' },
    }),
  );
  vi.stubGlobal('fetch', f);
  return f;
}

function fillValid() {
  fireEvent.change(screen.getByLabelText('اسمك زي ما هيظهر للطلاب'), { target: { value: 'سامي' } });
  fireEvent.click(screen.getByRole('radio', { name: 'مستر' }));
  fireEvent.change(screen.getByLabelText('الإيميل'), { target: { value: 's@example.com' } });
  fireEvent.change(screen.getByLabelText('كلمة السر'), { target: { value: 'supersecret' } });
  fireEvent.click(screen.getByRole('checkbox'));
  fireEvent.click(screen.getByRole('button', { name: 'solve' }));
}
const submit = () => fireEvent.click(screen.getByRole('button', { name: 'أنشئ حسابي' }));

beforeEach(() => {
  resets.mockClear();
  push.mockClear();
});
afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe('SignupForm', () => {
  it.each([
    [409, 'email_taken', 'الإيميل ده متسجل قبل كده'],
    [409, 'slug_taken', null],
    [403, 'captcha_failed', 'التحقق ما نجحش، جرّب تاني'],
    [400, 'validation_failed', 'في بيانات ناقصة أو مش مظبوطة، راجعها وجرّب تاني'],
    [429, 'rate_limited', 'محاولات كتير، جرّب بعد شوية'],
    [500, 'internal', 'حصلت مشكلة، جرّب تاني كمان شوية'],
  ])('%i %s resets the Turnstile widget and shows its message', async (status, code, text) => {
    reply(status, { error: { code, message: code } });
    render(<SignupForm siteKey="site-key" />);
    fillValid();
    submit();
    await waitFor(() => expect(resets).toHaveBeenCalledTimes(1));
    if (text) expect(await screen.findByText(text)).toBeTruthy();
    expect(push).not.toHaveBeenCalled();
  });

  it('sends turnstileToken when the widget is shown, and goes to /dashboard?welcome=1 on success', async () => {
    const f = reply(201, { accessToken: 'a.b.c', user: { id: 'u' }, tenant: { id: 't' } });
    render(<SignupForm siteKey="site-key" />);
    fillValid();
    submit();
    await waitFor(() => expect(push).toHaveBeenCalledWith('/dashboard?welcome=1'));
    const body = JSON.parse((f.mock.calls[0][1] as RequestInit).body as string);
    expect(body).toMatchObject({ turnstileToken: 'cf-token', acceptTerms: true, teacherName: 'سامي', displayName: 'سامي', honorific: 'mister' });
    expect(body).not.toHaveProperty('slug');
    expect(body).not.toHaveProperty('phone');
    expect(resets).not.toHaveBeenCalled();
  });

  it('without a site key: no widget and no turnstileToken', async () => {
    const f = reply(201, { accessToken: 'a.b.c', user: { id: 'u' }, tenant: { id: 't' } });
    render(<SignupForm siteKey="" />);
    expect(screen.queryByRole('button', { name: 'solve' })).toBeNull();
    fireEvent.change(screen.getByLabelText('اسمك زي ما هيظهر للطلاب'), { target: { value: 'سامي' } });
    fireEvent.click(screen.getByRole('radio', { name: 'أستاذ' }));
    fireEvent.change(screen.getByLabelText('الإيميل'), { target: { value: 's@example.com' } });
    fireEvent.change(screen.getByLabelText('كلمة السر'), { target: { value: 'supersecret' } });
    fireEvent.click(screen.getByRole('checkbox'));
    submit();
    await waitFor(() => expect(push).toHaveBeenCalled());
    expect(JSON.parse((f.mock.calls[0][1] as RequestInit).body as string)).not.toHaveProperty('turnstileToken');
  });

  it('the title is asked for and never guessed: none is preselected, and without one nothing is sent', async () => {
    const f = reply(201, { accessToken: 'a.b.c', user: { id: 'u' }, tenant: { id: 't' } });
    render(<SignupForm siteKey="" />);
    const radios = screen.getAllByRole('radio') as HTMLInputElement[];
    expect(radios.map((r) => r.value)).toEqual(['mister', 'ustaz', 'miss', 'ustaza']);
    expect(radios.some((r) => r.checked)).toBe(false);
    fireEvent.change(screen.getByLabelText('اسمك زي ما هيظهر للطلاب'), { target: { value: 'هدى سمير' } });
    fireEvent.change(screen.getByLabelText('الإيميل'), { target: { value: 'h@example.com' } });
    fireEvent.change(screen.getByLabelText('كلمة السر'), { target: { value: 'supersecret' } });
    fireEvent.click(screen.getByRole('checkbox'));
    submit();
    await screen.findByText('اختار لقبك');
    expect(f).not.toHaveBeenCalled();

    fireEvent.click(screen.getByRole('radio', { name: 'مس' }));
    submit();
    await waitFor(() => expect(push).toHaveBeenCalledWith('/dashboard?welcome=1'));
    expect(JSON.parse((f.mock.calls[0][1] as RequestInit).body as string)).toMatchObject({ teacherName: 'هدى سمير', honorific: 'miss' });
  });

  it('his own number is optional, sent the one way it is stored, and a wrong one is said before anything is sent', async () => {
    const f = reply(201, { accessToken: 'a.b.c', user: { id: 'u' }, tenant: { id: 't' } });
    render(<SignupForm siteKey="site-key" />);
    fillValid();
    const phone = screen.getByLabelText('رقم الواتساب بتاعك (اختياري)');
    fireEvent.change(phone, { target: { value: '0101234' } });
    submit();
    await screen.findByText(/رقم موبايل مصري مظبوط/);
    expect(f).not.toHaveBeenCalled();
    fireEvent.change(phone, { target: { value: '+20 101 234 5678' } });
    submit();
    await waitFor(() => expect(push).toHaveBeenCalled());
    expect(JSON.parse((f.mock.calls[0][1] as RequestInit).body as string)).toMatchObject({ phone: '01012345678' });
  });

  it('unticked terms and a short password send nothing', async () => {
    const f = reply(201, {});
    render(<SignupForm siteKey="" />);
    fireEvent.change(screen.getByLabelText('كلمة السر'), { target: { value: 'short' } });
    submit();
    await screen.findByText('لازم توافق على الشروط وسياسة الخصوصية');
    expect(screen.getByText('كلمة السر لازم 8 حروف على الأقل')).toBeTruthy();
    expect(f).not.toHaveBeenCalled();
  });
});
