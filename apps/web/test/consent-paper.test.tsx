// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { ApiError } from '@/lib/api';

const serverGet = vi.hoisted(() => vi.fn());
vi.mock('@/lib/api-server', async () => ({ serverGet, ApiError: (await vi.importActual<typeof import('@/lib/api')>('@/lib/api')).ApiError }));
vi.mock('next/navigation', () => ({
  notFound: () => {
    throw new Error('not found');
  },
}));
const { default: ConsentPaperPage } = await import('@/app/consent/page');

afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

it('prints the text guardians read, with room for the names and the signature', async () => {
  serverGet.mockResolvedValue({ version: 4, text: 'أوافق على أن يحتفظ المدرس ببيانات الطالب.' });
  render(await ConsentPaperPage());
  expect(screen.getByText('أوافق على أن يحتفظ المدرس ببيانات الطالب.')).toBeTruthy();
  for (const label of ['اسم المدرس:', 'اسم الطالب:', 'اسم ولي الأمر:', 'التوقيع:', 'التاريخ:']) expect(screen.getByText(label)).toBeTruthy();
  // Which text he signed: another one may come after it.
  expect(screen.getByText('نسخة النص رقم 4')).toBeTruthy();
  const print = vi.spyOn(window, 'print').mockImplementation(() => {});
  screen.getByRole('button', { name: 'اطبع الورقة' }).click();
  expect(print).toHaveBeenCalledOnce();
});

it('is no page at all while nobody is asked', async () => {
  serverGet.mockRejectedValue(new ApiError(404, 'not_found', 'x'));
  await expect(ConsentPaperPage()).rejects.toThrow('not found');
});
