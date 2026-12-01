import { isFamilyVisible } from './family-visibility';

describe('isFamilyVisible', () => {
  const ok = { status: 'submitted', essayState: 'none', totalMarks: '10.00' };

  it('a final, non-pending result of a running exam with marks is visible', () => {
    for (const status of ['submitted', 'timed_out']) for (const exam of ['ready', 'running', 'paused', 'finished']) expect(isFamilyVisible({ ...ok, status }, exam)).toBe(true);
    expect(isFamilyVisible({ ...ok, essayState: 'approved' }, 'finished')).toBe(true);
  });

  it('hidden: non-final status, pending essay, draft or deleted exam (R5), zero total marks (R5)', () => {
    for (const status of [null, 'in_progress', 'blocked']) expect(isFamilyVisible({ ...ok, status }, 'finished')).toBe(false);
    expect(isFamilyVisible({ ...ok, essayState: 'pending' }, 'finished')).toBe(false);
    expect(isFamilyVisible(ok, 'draft')).toBe(false);
    expect(isFamilyVisible(ok, 'deleted')).toBe(false);
    expect(isFamilyVisible({ ...ok, totalMarks: '0.00' }, 'finished')).toBe(false);
  });
});
