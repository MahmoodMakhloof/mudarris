import { NUDGE_KINDS, missingStepLabel, renderNudge, type NudgeContext } from './templates';

const ctx: NudgeContext = { gender: 'm', importUrl: 'https://mudarris.online/help/import', honorific: 'مستر أحمد', plansUrl: 'https://mudarris.online/plans', referralLink: 'https://mudarris.online/join?ref=T-ABC123', milestonesDone: 2, missingStep: 'إضافة 5 طلاب' };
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

const FEM: NudgeContext = { ...ctx, gender: 'f', honorific: 'ميس منى' };
// Masculine-only forms that must never appear in a feminine render (whole-word match).
const MASC_ONLY = ['ابدأ', 'سجّل', 'كمّل', 'اختار', 'فعّل', 'جدّد', 'جدّده', 'حدّث', 'راجع', 'رجّع', 'ارجع', 'اشترك', 'اتبع', 'حابب', 'تقدر', 'تسجّل', 'تستفيد', 'تفضل', 'تضيف', 'ترجع', 'خلّصت'];
const words = (t: string) => t.split(/[\s:.,،؟!؛()]+/).filter(Boolean);

describe('gendered address', () => {
  it('feminine renders use the feminine forms', () => {
    const body = (k: Parameters<typeof renderNudge>[0], c = FEM) => renderNudge(k, c).body;
    expect(body('trial_d1')).toContain('ابدأي');
    expect(body('trial_d1')).toContain('اتبعي');
    expect(body('trial_d7')).toContain('خلّصتي');
    expect(renderNudge('trial_d7', FEM).title).toContain('كمّلي');
    expect(body('trial_d25')).toContain('اختاري');
    expect(body('trial_d25')).toContain('فعّلي');
    expect(body('trial_d29')).toContain('تفضلي تضيفي');
    expect(body('trial_expired')).toContain('تقدري تسجّلي');
    expect(body('past_due_d5')).toContain('جدّدي');
    expect(body('winback_d7')).toContain('رجّعي');
    expect(body('winback_d30')).toContain('حابّة ترجعي');
  });

  it('masculine renders keep the masculine forms', () => {
    expect(renderNudge('trial_d1', ctx).body).toContain('ابدأ بالخطوات');
    expect(renderNudge('winback_d30', ctx).body).toContain('حابب ترجع');
  });

  it.each(NUDGE_KINDS)('%s: no masculine-only imperative in a feminine render', (k) => {
    const n = renderNudge(k, FEM);
    const w = new Set(words(`${n.subject} ${n.title} ${n.body}`));
    for (const m of MASC_ONLY) expect(w.has(m)).toBe(false);
  });
});

describe('content', () => {
  it('trial_d1 lists the 5 steps and links the import guide', () => {
    const b = renderNudge('trial_d1', ctx).body;
    for (let i = 1; i <= 5; i++) expect(b).toContain(`${i}. `);
    expect(b).toContain('إنشاء أول مجموعة');
    expect(b).toContain('https://mudarris.online/help/import');
    expect(renderNudge('trial_d1', { ...ctx, importUrl: undefined }).body).not.toContain('/help/import');
  });

  it.each(['winback_d7', 'winback_d30'] as const)('%s carries the free-month referral offer and link', (k) => {
    const b = renderNudge(k, ctx).body;
    expect(b).toContain('شهر هدية');
    expect(b).toContain(ctx.referralLink);
  });
});
