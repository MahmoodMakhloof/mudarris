// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { ConsentView } from '@/app/admin/consent/consent-view';

const adminFetch = vi.hoisted(() => vi.fn());
vi.mock('@/lib/admin-session', () => ({ adminFetch }));

const TEXT = 'بصفتي ولي أمر الطالب، أوافق على أن يحتفظ المدرس ببيانات الطالب ويستخدمها لمتابعته الدراسية فقط. '.repeat(2).trim();
const base = { asked: false, version: 1, acceptedFrom: 1, text: TEXT, texts: [{ version: 1, text: TEXT, createdAt: '2026-12-24T01:00:00.000Z' }], history: [] };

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

const open = async (consent: object) => {
  adminFetch.mockResolvedValueOnce(consent);
  await act(async () => void render(<ConsentView />));
};
const dialog = () => within(document.querySelector('dialog')!);
const reason = (v: string) => fireEvent.change(dialog().getByLabelText(/السبب/), { target: { value: v } });

it('nobody is asked until it is switched on, and the draft that came with the system is called a draft', async () => {
  await open(base);
  expect(screen.getByText('مش شغّال')).toBeTruthy();
  expect(screen.queryByRole('link', { name: 'ورقة مطبوعة' })).toBeNull();
  fireEvent.click(screen.getByRole('button', { name: 'ابدأ اطلبها' }));
  expect(dialog().getByRole('alert').textContent).toContain('مسودة');
  reason('المحامي وافق على النص');
  adminFetch.mockResolvedValueOnce({ ...base, asked: true, history: [{ at: '2026-12-24T02:00:00.000Z', action: 'admin.consent_switched', by: 'a@b.com', reason: 'المحامي وافق على النص', version: 1, asked: true }] });
  await act(async () => fireEvent.click(dialog().getByRole('button', { name: 'ابدأ اطلبها' })));
  expect(adminFetch).toHaveBeenLastCalledWith('/admin/consent', { method: 'PUT', body: JSON.stringify({ asked: true, reason: 'المحامي وافق على النص' }) });
  expect(screen.getByText('شغّال')).toBeTruthy();
  expect(screen.getByRole('link', { name: 'ورقة مطبوعة' }).getAttribute('href')).toBe('/consent');
  expect(screen.getByText('بدأنا نطلب الموافقة')).toBeTruthy();
});

it('a new text is a new version; asking everybody again is a choice', async () => {
  await open({ ...base, asked: true });
  fireEvent.click(screen.getByRole('button', { name: 'غيّر النص' }));
  const save = () => dialog().getByRole('button', { name: 'احفظ النص' }) as HTMLButtonElement;
  reason('نص المحامي');
  // The same text, or one too short to say anything, is not saved.
  expect(save().disabled).toBe(true);
  fireEvent.change(dialog().getByLabelText('النص'), { target: { value: 'قصير' } });
  expect(save().disabled).toBe(true);
  const next = `${TEXT} ويمكنني سحب الموافقة في أي وقت.`;
  fireEvent.change(dialog().getByLabelText('النص'), { target: { value: next } });
  fireEvent.click(dialog().getByLabelText('اطلبها تاني من اللي وافقوا قبل كده'));
  adminFetch.mockResolvedValueOnce({ ...base, asked: true, version: 2, acceptedFrom: 2, text: next, texts: [{ version: 2, text: next, createdAt: '2026-12-25T01:00:00.000Z' }, ...base.texts] });
  await act(async () => fireEvent.click(save()));
  expect(adminFetch).toHaveBeenLastCalledWith('/admin/consent/texts', { method: 'POST', body: JSON.stringify({ text: next, askAgain: true, reason: 'نص المحامي' }) });
  expect(screen.getByTestId('consent-text').textContent).toBe(next);
  expect(screen.getByRole('status').textContent).toBe('النص اتحفظ، نسخة رقم 2');
  // What the first guardians agreed to can still be read.
  expect(screen.getByText(/^نسخة رقم 1،/)).toBeTruthy();
});
