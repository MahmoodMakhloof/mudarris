// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { Newcomers, calledName, dueText, newcomerText, stepLabel, type Newcomer, type Owner } from '@/app/admin/reach';

const adminFetch = vi.hoisted(() => vi.fn());
vi.mock('@/lib/admin-session', () => ({ adminFetch }));

afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

const STEPS = ['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared'];
const sami: Owner = { tenantId: 't1', name: 'سامي', honorific: 'mister', phone: '01012345678', email: 's@example.com' };
const newcomer = (o: Partial<Newcomer> = {}): Newcomer => ({
  id: 't1',
  displayName: 'سامي',
  honorific: 'mister',
  ownerEmail: 's@example.com',
  ownerPhone: '01012345678',
  createdAt: new Date(Date.now() - 3 * 86_400_000).toISOString(),
  lastActivityAt: null,
  contactedAt: null,
  reached: [],
  ...o,
});

describe('what the admin writes', () => {
  it('has words of its own for every step the server knows', () => {
    const texts = STEPS.map((s) => newcomerText(sami, s));
    expect(new Set(texts).size).toBe(STEPS.length);
    for (const t of texts) expect(t).toMatch(/^أهلًا مستر سامي، معاك مدرِس\. .{40,}/);
    for (const s of STEPS) expect(stepLabel(s)).not.toBe(s);
    // A step of a newer server still gives a message that makes sense.
    expect(newcomerText(sami, 'new_step')).toContain('لو وقفت في حاجة');
  });

  it('calls him by his title, or by his name alone', () => {
    expect(calledName(sami)).toBe('مستر سامي');
    expect(calledName({ name: 'سامي', honorific: null })).toBe('سامي');
  });

  it('says when a trial or a paid period ends, and when it already did', () => {
    const now = Date.parse('2026-12-24T10:00:00Z');
    expect(dueText(sami, 'trial', '2026-12-27T22:00:00.000Z', now)).toContain('التجربة بتخلص الأحد 27 ديسمبر.');
    expect(dueText(sami, 'trial', '2026-12-20T22:00:00.000Z', now)).toContain('التجربة خلصت الأحد 20 ديسمبر.');
    expect(dueText(sami, 'past_due', '2026-12-20T22:00:00.000Z', now)).toContain('اشتراكك خلص الأحد 20 ديسمبر.');
  });
});

describe('the new teachers who stopped', () => {
  it('names the step each lacks, writes about it, and remembers that he was written to', async () => {
    adminFetch.mockResolvedValue({ contactedAt: new Date().toISOString() });
    render(<Newcomers steps={STEPS} items={[newcomer({ reached: ['group_created'] }), newcomer({ id: 't2', displayName: 'هدى', honorific: 'miss', ownerPhone: null })]} />);
    const [first, second] = screen.getAllByRole('listitem');
    expect(first.textContent).toContain('1 من 5');
    expect(first.textContent).toContain('ناقص يضيف طلابه');
    const wa = within(first).getByRole('link', { name: 'واتساب لـمستر سامي' });
    expect(new URL(wa.getAttribute('href')!).searchParams.get('text')).toBe(newcomerText(sami, 'students_added'));
    // No number: by mail.
    expect(within(second).getByRole('link', { name: 'إيميل لـمس هدى' }).getAttribute('href')).toMatch(/^mailto:s@example\.com\?subject=/);

    expect(first.textContent).not.toContain('كلّمته');
    wa.addEventListener('click', (e) => e.preventDefault());
    await act(async () => void fireEvent.click(wa));
    expect(adminFetch).toHaveBeenCalledWith('/admin/tenants/t1/contacted', { method: 'POST', body: '{}' });
    expect(first.textContent).toContain('كلّمته');
    expect(second.textContent).not.toContain('كلّمته');
  });

  it('shows a few, and the rest when asked', () => {
    render(<Newcomers steps={STEPS} items={Array.from({ length: 9 }, (_, i) => newcomer({ id: `t${i}` }))} />);
    expect(screen.getAllByRole('listitem')).toHaveLength(6);
    fireEvent.click(screen.getByRole('button', { name: 'كل الجداد (9)' }));
    expect(screen.getAllByRole('listitem')).toHaveLength(9);
  });
});
