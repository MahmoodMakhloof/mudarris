// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { PasswordLink } from '@/app/admin/tenants/[id]/password-link';

const adminFetch = vi.hoisted(() => vi.fn());
vi.mock('@/lib/admin-session', () => ({ adminFetch }));

const LINK = `https://mudarris.online/reset-password#token=${'a'.repeat(43)}`;

beforeEach(() => {
  // jsdom has no modal dialogs.
  HTMLDialogElement.prototype.showModal = function () {
    this.open = true;
  };
  HTMLDialogElement.prototype.close = function () {
    this.open = false;
    this.dispatchEvent(new Event('close'));
  };
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

it('makes the link once asked, offers WhatsApp, and forgets it when closed', async () => {
  adminFetch.mockResolvedValue({ email: 'sami@mail.com', link: LINK, expiresAt: '2026-12-25T01:00:00.000Z' });
  const issued = vi.fn();
  render(<PasswordLink id="t1" phone={null} onIssued={issued} />);
  fireEvent.click(screen.getByRole('button', { name: 'رابط كلمة سر جديدة' }));
  expect(adminFetch).not.toHaveBeenCalled();
  await act(async () => fireEvent.click(screen.getByRole('button', { name: 'اعمل الرابط' })));
  expect(adminFetch).toHaveBeenCalledWith('/admin/tenants/t1/password-link', { method: 'POST', body: '{}' });
  expect(issued).toHaveBeenCalledOnce();
  expect(screen.getByTestId('password-link').textContent).toBe(LINK);
  const wa = new URL(screen.getByRole('link', { name: 'ابعته واتساب' }).getAttribute('href')!);
  expect(wa.host).toBe('wa.me');
  expect(wa.searchParams.get('text')).toContain(LINK);
  act(() => document.querySelector('dialog')!.close());
  expect(screen.queryByTestId('password-link')).toBeNull();
});

it('says which number is his before the link is made, and sends it there', async () => {
  adminFetch.mockResolvedValue({ email: 'sami@mail.com', link: LINK, expiresAt: '2026-12-25T01:00:00.000Z' });
  render(<PasswordLink id="t1" phone="01012345678" onIssued={() => {}} />);
  fireEvent.click(screen.getByRole('button', { name: 'رابط كلمة سر جديدة' }));
  expect(screen.getByText('01012345678')).toBeTruthy();
  await act(async () => fireEvent.click(screen.getByRole('button', { name: 'اعمل الرابط' })));
  const wa = new URL(screen.getByRole('link', { name: 'ابعته واتساب' }).getAttribute('href')!);
  expect(wa.pathname).toBe('/201012345678');
  expect(wa.searchParams.get('text')).toContain(LINK);
});

it('says so when it fails', async () => {
  adminFetch.mockRejectedValue(new Error('network'));
  render(<PasswordLink id="t1" phone={null} onIssued={() => {}} />);
  fireEvent.click(screen.getByRole('button', { name: 'رابط كلمة سر جديدة' }));
  await act(async () => fireEvent.click(screen.getByRole('button', { name: 'اعمل الرابط' })));
  expect(screen.getByRole('alert').textContent).toContain('جرّب تاني');
});
