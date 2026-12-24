// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { ForgotForm } from '@/app/(auth)/forgot-password/forgot-form';

const SENT = 'لو الإيميل متسجل هيوصلك لينك خلال دقايق';

function reply(status: number, body?: unknown) {
  vi.stubGlobal(
    'fetch',
    vi.fn(async () => new Response(body === undefined ? null : JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } })),
  );
}
function send() {
  fireEvent.change(screen.getByLabelText('الإيميل'), { target: { value: 'x@example.com' } });
  fireEvent.click(screen.getByRole('button', { name: 'ابعت اللينك' }));
}

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe('ForgotForm', () => {
  it.each([202, 400, 404])('%i reads as sent (no account enumeration)', async (status) => {
    reply(status, status === 202 ? { status: 'accepted' } : { error: { code: 'x', message: 'x' } });
    render(<ForgotForm />);
    send();
    expect(await screen.findByText(SENT)).toBeTruthy();
  });

  it('a server that sends no mail never says «wait for it»: it leads to who can help', async () => {
    reply(202, { status: 'email_off' });
    render(<ForgotForm />);
    send();
    expect((await screen.findByRole('link', { name: 'كلّمنا' })).getAttribute('href')).toBe('/contact');
    expect(screen.queryByText(SENT)).toBeNull();
  });

  it.each([500, 502, 503])('%i shows the general error, not «sent»', async (status) => {
    reply(status, { error: { code: 'internal', message: 'x' } });
    render(<ForgotForm />);
    send();
    expect(await screen.findByText('حصلت مشكلة، جرّب تاني كمان شوية')).toBeTruthy();
    expect(screen.queryByText(SENT)).toBeNull();
  });

  it('429 shows the rate-limit message', async () => {
    reply(429, { error: { code: 'rate_limited', message: 'x' } });
    render(<ForgotForm />);
    send();
    expect(await screen.findByText('محاولات كتير، جرّب بعد شوية')).toBeTruthy();
  });
});
