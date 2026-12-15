// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ResetForm } from '@/app/(auth)/reset-password/reset-form';

const order: string[] = [];
let fetchMock: ReturnType<typeof vi.fn>;

function reply(status: number, body?: unknown) {
  fetchMock = vi.fn(async (url: string, _init?: RequestInit) => {
    order.push(`fetch ${url}`);
    return new Response(body === undefined ? null : JSON.stringify(body), {
      status,
      headers: body === undefined ? {} : { 'content-type': 'application/json' },
    });
  });
  vi.stubGlobal('fetch', fetchMock);
}

function fill(pw: string, confirm: string) {
  fireEvent.change(screen.getByLabelText('كلمة السر الجديدة'), { target: { value: pw } });
  fireEvent.change(screen.getByLabelText('أكّد كلمة السر'), { target: { value: confirm } });
  fireEvent.click(screen.getByRole('button', { name: 'غيّر كلمة السر' }));
}

beforeEach(() => {
  order.length = 0;
  window.history.replaceState(null, '', '/reset-password#token=abc');
  const real = window.history.replaceState.bind(window.history);
  vi.spyOn(window.history, 'replaceState').mockImplementation((data, unused, url) => {
    order.push(`replaceState ${String(url)}`);
    real(data, unused, url);
  });
});

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('ResetForm', () => {
  it('clears the fragment with history.replaceState before any fetch, then posts {token, newPassword}', async () => {
    reply(204);
    render(<ResetForm />);
    await screen.findByLabelText('كلمة السر الجديدة');
    expect(window.history.replaceState).toHaveBeenCalledWith(null, '', '/reset-password');
    expect(window.location.hash).toBe('');
    fill('newpass123', 'newpass123');
    await screen.findByText('اتغيرت كلمة السر. افتح التطبيق وادخل بيها.');
    expect(order[0]).toBe('replaceState /reset-password');
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe('/api/auth/password-reset/confirm');
    expect((init as RequestInit).method).toBe('POST');
    expect(JSON.parse((init as RequestInit).body as string)).toEqual({ token: 'abc', newPassword: 'newpass123' });
    expect(screen.getByRole('link', { name: /دخول|ادخل/ }).getAttribute('href')).toBe('/login');
  });

  it('mismatched passwords send nothing', async () => {
    reply(204);
    render(<ResetForm />);
    await screen.findByLabelText('كلمة السر الجديدة');
    fill('newpass123', 'newpass124');
    await screen.findByText('كلمتين السر مش زي بعض');
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('a short password sends nothing', async () => {
    reply(204);
    render(<ResetForm />);
    await screen.findByLabelText('كلمة السر الجديدة');
    fill('short', 'short');
    await screen.findByText('كلمة السر لازم 8 حروف على الأقل');
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('400 invalid_token shows the expired message and a link to /forgot-password', async () => {
    reply(400, { error: { code: 'invalid_token', message: 'Invalid or expired reset link' } });
    render(<ResetForm />);
    await screen.findByLabelText('كلمة السر الجديدة');
    fill('newpass123', 'newpass123');
    await screen.findByText('اللينك ناقص أو قديم');
    expect(screen.getByRole('link', { name: /لينك جديد/ }).getAttribute('href')).toBe('/forgot-password');
  });

  it('no token in the fragment: the expired message, no form, no fetch', async () => {
    reply(204);
    window.history.replaceState(null, '', '/reset-password');
    render(<ResetForm />);
    await screen.findByText('اللينك ناقص أو قديم');
    expect(screen.queryByLabelText('كلمة السر الجديدة')).toBeNull();
    await waitFor(() => expect(fetchMock).not.toHaveBeenCalled());
  });
});
