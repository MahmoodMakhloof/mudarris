import { NUDGE_KINDS, missingStepLabel, renderNudge, type NudgeContext } from './templates';

const ctx: NudgeContext = { honorific: 'مستر أحمد', plansUrl: 'https://mudarris.online/plans', referralLink: 'https://mudarris.online/join?ref=T-ABC123', milestonesDone: 2, missingStep: 'إضافة 5 طلاب' };
const AR = /[؀-ۿ]/;

describe('renderNudge', () => {
  it.each(NUDGE_KINDS)('%s renders Arabic with no unreplaced placeholder', (k) => {
    const n = renderNudge(k, ctx);
    for (const s of [n.subject, n.title, n.body]) {
      expect(s.length).toBeGreaterThan(0);
      expect(s).toMatch(AR);
      expect(s).not.toMatch(/[{}]|undefined|null/);
    }
    expect(n.body).toContain('مستر أحمد');
  });

  it('trial_d7 states "X of 5" from milestonesDone and names the missing step', () => {
    const n = renderNudge('trial_d7', ctx);
    expect(n.body).toContain('2 من 5');
    expect(n.body).toContain('إضافة 5 طلاب');
    expect(renderNudge('trial_d7', { ...ctx, milestonesDone: 4 }).body).toContain('4 من 5');
  });

  it('trial_d25 mentions 5 days and the referral link', () => {
    const n = renderNudge('trial_d25', ctx);
    expect(n.body).toContain('5 أيام');
    expect(n.body).toContain(ctx.referralLink);
    expect(renderNudge('trial_d25', { ...ctx, referralLink: undefined }).body).not.toContain('join?ref');
  });

  it('trial_expired says data is safe and money/attendance still work', () => {
    const b = renderNudge('trial_expired', ctx).body;
    expect(b).toContain('أمان');
    expect(b).toContain('الدفعات');
    expect(b).toContain('الحضور');
  });

  it('uses the checkout link when given, else the plans page', () => {
    expect(renderNudge('trial_d29', { ...ctx, checkoutUrl: 'https://pay/x' }).body).toContain('https://pay/x');
    expect(renderNudge('trial_d29', ctx).body).toContain(ctx.plansUrl);
  });

  it('is teacher-facing only: no parent wording', () => {
    for (const k of NUDGE_KINDS) {
      const n = renderNudge(k, ctx);
      expect(`${n.subject} ${n.title} ${n.body}`).not.toMatch(/ولي الأمر|أولياء|الأهالي|ابنك|ابنكم/);
    }
  });

  it('missingStepLabel maps checklist keys', () => {
    expect(missingStepLabel('attendance_taken')).toBeTruthy();
    expect(missingStepLabel('nope')).toBeUndefined();
    expect(missingStepLabel(undefined)).toBeUndefined();
  });
});
