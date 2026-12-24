// @vitest-environment jsdom
import { act, cleanup, render, screen } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { AdminDashboard } from '@/app/admin/dashboard';

const adminFetch = vi.hoisted(() => vi.fn());
vi.mock('@/lib/admin-session', () => ({ adminFetch }));

afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

const open = async (items: object[]) => {
  adminFetch.mockImplementation(async (path: string) => {
    if (path === '/admin/erasures') return { items };
    if (path === '/admin/stats') return { tenantsByStatus: { active: 1, trial: 0, past_due: 0, suspended: 0, cancelled: 0 }, signups7d: 0, signups30d: 0, activeStudentsTotal: 0 };
    if (path === '/admin/newcomers') return { steps: [], items: [] };
    return { items: [], total: 0, page: 1 };
  });
  await act(async () => void render(<AdminDashboard />));
};

it('says nothing about erasing while nobody asked', async () => {
  await open([]);
  expect(screen.queryByText('طلبوا مسح حسابهم')).toBeNull();
});

it('names who waits and gives the command to run on the server, and has no button that erases', async () => {
  await open([{ tenantId: 't1', displayName: 'أ. سامي', ownerEmail: 'sami@example.com', requestedAt: '2026-12-20T10:00:00.000Z' }]);
  const section = screen.getByRole('region', { name: 'طلبوا مسح حسابهم' });
  expect(section.textContent).toContain('mudarris erase-teacher sami@example.com');
  expect(screen.getByRole('link', { name: 'أ. سامي' }).getAttribute('href')).toBe('/admin/tenants/t1');
  expect(section.querySelectorAll('button')).toHaveLength(0);
});
