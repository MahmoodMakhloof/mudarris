// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactElement } from 'react';
import { renderToString } from 'react-dom/server';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const push = vi.fn();
vi.mock('next/navigation', () => ({ useRouter: () => ({ push, replace: push }) }));
vi.mock('@/lib/turnstile', () => ({ Turnstile: () => null }));

const { LoginForm } = await import('@/app/(auth)/login/login-form');
const { ForgotForm } = await import('@/app/(auth)/forgot-password/forgot-form');
const { SignupForm } = await import('@/app/(auth)/signup/signup-form');
const { AdminLoginForm } = await import('@/app/admin/login/login-form');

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
const sentBody = (f: ReturnType<typeof reply>) => JSON.parse((f.mock.calls[0][1] as RequestInit).body as string);

/**
 * The page as a slow phone has it: the server HTML is on screen and the scripts are still on their way.
 * `fill` types into that HTML; only then does React take the form over.
 */
function hydrateAfter(ui: ReactElement, fill: (root: HTMLElement) => void) {
  const container = document.createElement('div');
  document.body.appendChild(container);
  container.innerHTML = renderToString(ui);
  fill(container);
  return render(ui, { container, hydrate: true });
}
const type = (root: HTMLElement, name: string, value: string) => {
  (root.querySelector(`input[name="${name}"]`) as HTMLInputElement).value = value;
};
const submitButton = (name: string) => screen.getByRole('button', { name }) as HTMLButtonElement;

beforeEach(() => push.mockClear());
afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe('a form filled before its scripts arrive', () => {
  it('server HTML: the submit button waits for the scripts', () => {
    const html = renderToString(<LoginForm next="/dashboard" />);
    expect(html).toMatch(/<button[^>]*type="submit"[^>]*disabled=""/);
  });

  it('login: sends what was typed, and typing in one field does not clear the other', async () => {
    const f = reply(200, { accessToken: 'a.b.c', user: { id: 'u' }, tenant: { id: 't' }, mustChangePassword: false });
    hydrateAfter(<LoginForm next="/dashboard" />, (root) => {
      type(root, 'email', 'sami@example.com');
      type(root, 'password', 'supersecre');
    });
    await waitFor(() => expect(submitButton('ادخل').disabled).toBe(false));
    // one more letter after the scripts arrived: the email typed earlier must survive the re-render
    fireEvent.change(screen.getByLabelText('كلمة السر'), { target: { value: 'supersecret' } });
    expect((screen.getByLabelText('الإيميل') as HTMLInputElement).value).toBe('sami@example.com');
    fireEvent.click(submitButton('ادخل'));
    await waitFor(() => expect(f).toHaveBeenCalledTimes(1));
    expect(sentBody(f)).toMatchObject({ email: 'sami@example.com', password: 'supersecret' });
    expect(screen.queryByText('اكتب إيميل صح')).toBeNull();
  });

  it('forgot password: sends the email typed earlier', async () => {
    const f = reply(202, { status: 'accepted' });
    hydrateAfter(<ForgotForm />, (root) => type(root, 'email', 'sami@example.com'));
    await waitFor(() => expect(submitButton('ابعت اللينك').disabled).toBe(false));
    fireEvent.click(submitButton('ابعت اللينك'));
    await waitFor(() => expect(f).toHaveBeenCalledTimes(1));
    expect(sentBody(f)).toEqual({ email: 'sami@example.com' });
  });

  it('admin sign-in: sends all three fields, the code reduced to its digits', async () => {
    const f = reply(200, { accessToken: 'a.b.c' });
    hydrateAfter(<AdminLoginForm next="/admin" />, (root) => {
      type(root, 'email', 'admin@example.com');
      type(root, 'password', 'supersecret');
      type(root, 'totp', '123 456');
    });
    await waitFor(() => expect(submitButton('ادخل').disabled).toBe(false));
    fireEvent.click(submitButton('ادخل'));
    await waitFor(() => expect(f).toHaveBeenCalledTimes(1));
    expect(sentBody(f)).toMatchObject({ email: 'admin@example.com', password: 'supersecret', totp: '123456' });
  });

  it('sign-up: name, title, email, password, address and the terms box all count', async () => {
    const f = vi.fn(async (url: string, _init?: RequestInit) =>
      String(url).includes('/public/slug-available')
        ? new Response(JSON.stringify({ slug: 'mona', available: true, reason: null }), { status: 200, headers: { 'content-type': 'application/json' } })
        : new Response(JSON.stringify({ accessToken: 'a.b.c', user: { id: 'u' }, tenant: { id: 't' } }), { status: 201, headers: { 'content-type': 'application/json' } }),
    );
    vi.stubGlobal('fetch', f);
    hydrateAfter(<SignupForm siteKey="" />, (root) => {
      type(root, 'teacherName', 'منى عادل');
      (root.querySelector('input[name="honorific"][value="ustaza"]') as HTMLInputElement).checked = true;
      type(root, 'email', 'mona@example.com');
      type(root, 'password', 'supersecret');
      type(root, 'slug', 'Mona');
      (root.querySelector('input[name="acceptTerms"]') as HTMLInputElement).checked = true;
    });
    await waitFor(() => expect(submitButton('أنشئ حسابي').disabled).toBe(false));
    // the address is adopted in the form the field itself would have given it
    expect((screen.getByLabelText(/رابط صفحتك/) as HTMLInputElement).value).toBe('mona');
    fireEvent.click(submitButton('أنشئ حسابي'));
    await waitFor(() => expect(push).toHaveBeenCalledWith('/dashboard?welcome=1'));
    const post = f.mock.calls.find(([url]) => String(url).includes('/auth/web/signup'));
    expect(JSON.parse((post![1] as RequestInit).body as string)).toEqual({
      email: 'mona@example.com',
      password: 'supersecret',
      teacherName: 'منى عادل',
      displayName: 'منى عادل',
      honorific: 'ustaza',
      acceptTerms: true,
      slug: 'mona',
    });
  });
});
