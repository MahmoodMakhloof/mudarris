/**
 * Arabic (Egyptian register) lifecycle nudges, sent to the teacher (owner) only: never parent-facing,
 * and no template mentions parents or the family app. Digits are Western. `honorific` is the teacher's
 * spoken reference from `teacherRef(TeacherVoice)` (e.g. "مستر أحمد").
 */
export type NudgeKind =
  | 'trial_d1' | 'trial_d7' | 'trial_d25' | 'trial_d29' | 'trial_expired'
  | 'renewal_m3' | 'past_due_d0' | 'past_due_d3' | 'past_due_d5'
  | 'winback_d7' | 'winback_d30';

export const NUDGE_KINDS: readonly NudgeKind[] = [
  'trial_d1', 'trial_d7', 'trial_d25', 'trial_d29', 'trial_expired',
  'renewal_m3', 'past_due_d0', 'past_due_d3', 'past_due_d5', 'winback_d7', 'winback_d30',
];

export interface NudgeContext {
  honorific: string;
  /** The teacher's gender (teacher_profiles.gender): every address to the teacher agrees with it. */
  gender: 'm' | 'f';
  daysLeft?: number;
  /** The plan the teacher is on, as the admin named it. */
  planName?: string;
  milestonesDone?: number;
  missingStep?: string;
  plansUrl: string;
  checkoutUrl?: string;
  referralLink?: string;
  /** Import guide. Not sent today: there is neither an import feature nor a guide page. */
  importUrl?: string;
}

export interface Nudge { subject: string; title: string; body: string }

/** Arabic label for the first unfinished onboarding checklist item (keys from OnboardingService.CHECKLIST_KEYS). */
const STEP_AR: Record<string, string> = {
  group_created: 'إنشاء أول مجموعة',
  students_added: 'إضافة 5 طلاب',
  attendance_taken: 'تسجيل حضور أول حصة',
  invoices_issued: 'بدء حسابات الشهر',
  family_code_shared: 'مشاركة كود الدخول مع طلابك',
};
export const missingStepLabel = (key: string | undefined): string | undefined => (key ? STEP_AR[key] ?? undefined : undefined);

function days(n: number): string {
  if (n <= 0) return 'النهاردة';
  if (n === 1) return 'يوم واحد';
  if (n === 2) return 'يومين';
  return n <= 10 ? `${n} أيام` : `${n} يوم`;
}

/** Ordered checklist shown in the welcome email (same items as OnboardingService.CHECKLIST_KEYS). */
export const CHECKLIST_STEPS_AR: readonly string[] = ['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared'].map((k) => STEP_AR[k]);

const pay = (c: NudgeContext) => c.checkoutUrl ?? c.plansUrl;
const lines = (...l: (string | false | undefined)[]) => l.filter((x): x is string => !!x).join('\n');
const REFERRAL_OFFER = 'ولو رشّحت مدرِس لزميل ليك واشترك، كل واحد فيكم ياخد شهر هدية';

export function renderNudge(kind: NudgeKind, c: NudgeContext): Nudge {
  const h = c.honorific;
  const f = c.gender === 'f';
  /** Masculine / feminine form of a word addressed to the teacher. */
  const g = (m: string, fm: string) => (f ? fm : m);
  const referral = c.referralLink && `${REFERRAL_OFFER}. رابطك: ${c.referralLink}`;
  switch (kind) {
    case 'trial_d1':
      return {
        subject: `أهلاً ${g('بيك', 'بيكي')} في مدرِس`,
        title: `أهلاً يا ${h}`,
        body: lines(
          `أهلاً يا ${h}،`,
          `حسابك جاهز، وقدامك ${days(c.daysLeft ?? 30)} تجربة مجانية${c.planName ? ` بحدود باقة «${c.planName}»` : ''}، من غير كارت.`,
          `${g('ابدأ', 'ابدأي')} بالخطوات الـ5 دي:`,
          ...CHECKLIST_STEPS_AR.map((x, i) => `${i + 1}. ${x}`),
          c.importUrl && `عندك طلاب على إكسل؟ ${g('اتبع', 'اتبعي')} دليل الاستيراد: ${c.importUrl}`,
        ),
      };
    case 'trial_d7': {
      const done = c.milestonesDone ?? 0;
      return {
        subject: 'خطوتك الجاية في مدرِس',
        title: g('كمّل تجهيز حسابك', 'كمّلي تجهيز حسابك'),
        body: lines(
          `يا ${h}، ${g('خلّصت', 'خلّصتي')} ${done} من 5 خطوات لتجهيز حسابك.`,
          c.missingStep ? `الخطوة الجاية: ${c.missingStep}.` : `${g('كمّل', 'كمّلي')} الخطوات الباقية عشان ${g('تستفيد', 'تستفيدي')} من التجربة بالكامل.`,
          'كل خطوة بتوفرلك وقت في الإدارة اليومية.',
        ),
      };
    }
    case 'trial_d25': {
      const left = c.daysLeft ?? 5;
      return {
        subject: `فاضل ${days(left)} على نهاية تجربتك`,
        title: `التجربة فاضلها ${days(left)}`,
        body: lines(
          `يا ${h}، فاضل ${days(left)} على نهاية فترة التجربة المجانية.`,
          `${g('اختار', 'اختاري')} الخطة المناسبة و${g('فعّل', 'فعّلي')} اشتراكك: ${c.plansUrl}`,
          referral,
        ),
      };
    }
    case 'trial_d29': {
      const left = c.daysLeft ?? 1;
      return {
        subject: 'تجربتك بتخلص بكرة',
        title: 'تجربتك بتخلص بكرة',
        body: lines(
          `يا ${h}، تجربتك بتخلص بعد ${days(left)}.`,
          `${g('فعّل', 'فعّلي')} اشتراكك دلوقتي عشان ${g('تفضل تضيف', 'تفضلي تضيفي')} طلاب ومساعدين من غير توقف: ${pay(c)}`,
          'بياناتك كلها محفوظة في كل الأحوال.',
        ),
      };
    }
    case 'trial_expired':
      return {
        subject: 'انتهت فترة التجربة وبياناتك في أمان',
        title: 'انتهت فترة التجربة',
        body: lines(
          `يا ${h}، فترة التجربة خلصت.`,
          `بياناتك كلها في أمان ومحفوظة، و${g('تقدر', 'تقدري')} ${g('تسجّل', 'تسجّلي')} الدفعات والحضور زي ما هو.`,
          `اللي اتوقف هو إضافة طلاب أو مساعدين جدد. ${g('اشترك', 'اشتركي')} من هنا و${g('كمّل', 'كمّلي')}: ${pay(c)}`,
        ),
      };
    case 'renewal_m3':
      return {
        subject: 'اشتراكك هيتجدد قريب',
        title: 'اشتراكك هيتجدد قريب',
        body: lines(`يا ${h}، اشتراكك هيتجدد خلال ${days(c.daysLeft ?? 3)}.`, `${g('راجع', 'راجعي')} وسيلة الدفع من هنا: ${pay(c)}`),
      };
    case 'past_due_d0':
      return {
        subject: `تعذّر تجديد اشتراكك، ${g('حدّث', 'حدّثي')} وسيلة الدفع`,
        title: 'تعذّر تجديد الاشتراك',
        body: lines(`يا ${h}، ماقدرناش نجدد اشتراكك.`, 'حسابك شغال بكل مميزاته لمدة 5 أيام.', `${g('حدّث', 'حدّثي')} وسيلة الدفع من هنا: ${pay(c)}`),
      };
    case 'past_due_d3':
      return {
        subject: 'فاضل يومين على انتهاء مهلة التجديد',
        title: 'مهلة التجديد قربت تخلص',
        body: lines(`يا ${h}، اشتراكك لسه ما اتجددش وفاضل يومين على آخر المهلة.`, `${g('جدّده', 'جدّديه')} من هنا: ${pay(c)}`),
      };
    case 'past_due_d5':
      return {
        subject: 'آخر يوم في مهلة التجديد',
        title: 'آخر يوم في المهلة',
        body: lines(`يا ${h}، النهاردة آخر يوم في مهلة اشتراكك.`, 'بياناتك هتفضل محفوظة، بس هيتوقف إضافة طلاب ومساعدين جدد.', `${g('جدّد', 'جدّدي')} دلوقتي: ${pay(c)}`),
      };
    case 'winback_d7':
      return {
        subject: `وحشتنا يا ${h}`,
        title: g('ارجع كمّل مع مدرِس', 'ارجعي كمّلي مع مدرِس'),
        body: lines(
          `يا ${h}، حسابك لسه محفوظ بكل بياناته.`,
          `${g('فعّل', 'فعّلي')} اشتراكك و${g('رجّع', 'رجّعي')} إضافة الطلاب والمساعدين: ${pay(c)}`,
          referral,
        ),
      };
    case 'winback_d30':
      return {
        subject: 'بياناتك لسه محفوظة عندنا',
        title: 'لسه فاكرينك',
        body: lines(
          `يا ${h}، بقالك شهر من غير اشتراك، وبياناتك كلها لسه محفوظة.`,
          `لو ${g('حابب', 'حابّة')} ${g('ترجع', 'ترجعي')}، ${g('اختار', 'اختاري')} خطتك من هنا: ${pay(c)}`,
          referral,
        ),
      };
  }
}
