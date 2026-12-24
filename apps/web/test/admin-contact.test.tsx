// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { ContactView } from '@/app/admin/contact/contact-view';
import { ApiError } from '@/lib/api';

const adminFetch = vi.hoisted(() => vi.fn());
vi.mock('@/lib/admin-session', () => ({ adminFetch }));

afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

const open = async (contact: object) => {
  adminFetch.mockResolvedValueOnce(contact);
  await act(async () => void render(<ContactView />));
};
const field = (label: string) => screen.getByLabelText(label) as HTMLInputElement;
const save = () => screen.getByRole('button', { name: 'احفظ' }) as HTMLButtonElement;

it('says that there is no number yet, takes one as people write it, and shows it back the same way', async () => {
  await open({ whatsapp: null, email: 'hello@mudarris.online' });
  expect(screen.getByRole('alert').textContent).toContain('مفيش رقم واتساب');
  expect(field('الإيميل').value).toBe('hello@mudarris.online');
  expect(save().disabled).toBe(true);
  fireEvent.change(field('رقم الواتساب'), { target: { value: ' 01012345678' } });
  adminFetch.mockResolvedValueOnce({ whatsapp: '201012345678', email: 'hello@mudarris.online' });
  await act(async () => fireEvent.click(save()));
  expect(adminFetch).toHaveBeenLastCalledWith('/admin/contact', { method: 'PUT', body: JSON.stringify({ whatsapp: '01012345678', email: 'hello@mudarris.online' }) });
  expect(field('رقم الواتساب').value).toBe('01012345678');
  expect(screen.queryByRole('alert')).toBeNull();
  expect(screen.getByRole('status').textContent).toContain('اتحفظت');
  expect(save().disabled).toBe(true);
});

it('keeps what was typed when the server refuses the number, and never sends a mail that is none', async () => {
  await open({ whatsapp: '966501234567', email: 'a@b.co' });
  expect(field('رقم الواتساب').value).toBe('+966501234567');
  fireEvent.change(field('الإيميل'), { target: { value: 'nobody' } });
  expect(save().disabled).toBe(true);
  fireEvent.change(field('الإيميل'), { target: { value: 'a@b.co' } });
  fireEvent.change(field('رقم الواتساب'), { target: { value: '0123' } });
  adminFetch.mockRejectedValueOnce(new ApiError(400, 'validation_failed', 'x'));
  await act(async () => fireEvent.click(save()));
  expect(screen.getByRole('alert').textContent).toContain('الرقم مش صح');
  expect(field('رقم الواتساب').value).toBe('0123');
});
