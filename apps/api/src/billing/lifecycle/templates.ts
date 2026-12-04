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
  daysLeft?: number;
  milestonesDone?: number;
  missingStep?: string;
  plansUrl: string;
  checkoutUrl?: string;
  referralLink?: string;
}

export interface Nudge { subject: string; title: string; body: string }

/** Arabic label for the first unfinished onboarding checklist item (keys from OnboardingService.CHECKLIST_KEYS). */
const STEP_AR: Record<string, string> = {
  group_created: 'إنشاء أول مجموعة',
  students_added: 'إضافة 5 طلاب',
  attendance_taken: 'تسجيل حضور أول حصة',
  invoices_issued: 'إصدار أول فواتير',
  family_code_shared: 'مشاركة كود الدخول مع طلابك',
};
export const missingStepLabel = (key: string | undefined): string | undefined => (key ? STEP_AR[key] ?? undefined : undefined);

function days(n: number): string {
  if (n <= 0) return 'النهاردة';
  if (n === 1) return 'يوم واحد';
  if (n === 2) return 'يومين';
  return n <= 10 ? `${n} أيام` : `${n} يوم`;
}

const pay = (c: NudgeContext) => c.checkoutUrl ?? c.plansUrl;
const lines = (...l: (string | false | undefined)[]) => l.filter((x): x is string => !!x).join('\n');

export function renderNudge(kind: NudgeKind, c: NudgeContext): Nudge {
  const h = c.honorific;
  switch (kind) {
    case 'trial_d1':
      return {
        subject: 'أهلاً بيك في مدرّس',
        title: `أهلاً يا ${h}`,
        body: lines(
          `أهلاً يا ${h}،`,
          'حسابك جاهز وعندك 30 يوم تجربة بكل مميزات خطة برو من غير كارت.',
          'ابدأ بإنشاء أول مجموعة وإضافة طلابك، وبعدها سجّل الحضور والدفعات من نفس المكان.',
        ),
      };
    case 'trial_d7': {
      const done = c.milestonesDone ?? 0;
      return {
        subject: 'خطوتك الجاية في مدرّس',
        title: 'كمّل تجهيز حسابك',
        body: lines(
          `يا ${h}، خلّصت ${done} من 5 خطوات لتجهيز حسابك.`,
          c.missingStep ? `الخطوة الجاية: ${c.missingStep}.` : 'كمّل الخطوات الباقية عشان تستفيد من التجربة بالكامل.',
          'بقالك أكتر من أسبوع في التجربة، وكل خطوة بتوفرلك وقت في الإدارة اليومية.',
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
          `اختار الخطة المناسبة وفعّل اشتراكك: ${c.plansUrl}`,
          c.referralLink && `ولو عندك زميل مدرّس، ابعتله رابطك: ${c.referralLink}. لما يشترك، كل واحد فيكم ياخد شهر هدية.`,
        ),
      };
    }
    case 'trial_d29': {
      const left = c.daysLeft ?? 1;
      return {
        subject: 'تجربتك بتخلص بكرة',
        title: 'آخر يوم تقريبًا في التجربة',
        body: lines(
          `يا ${h}، تجربتك بتخلص بعد ${days(left)}.`,
          `فعّل اشتراكك دلوقتي عشان تفضل تضيف طلاب ومساعدين من غير توقف: ${pay(c)}`,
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
          'بياناتك كلها في أمان ومحفوظة، وتقدر تسجّل الدفعات والحضور زي ما هو.',
          `اللي اتوقف هو إضافة طلاب أو مساعدين جدد. اشترك من هنا وكمّل: ${pay(c)}`,
        ),
      };
    case 'renewal_m3':
      return {
        subject: 'اشتراكك هيتجدد قريب',
        title: 'اشتراكك هيتجدد قريب',
        body: lines(`يا ${h}، اشتراكك هيتجدد خلال ${days(c.daysLeft ?? 3)}.`, `راجع وسيلة الدفع من هنا: ${pay(c)}`),
      };
    case 'past_due_d0':
      return {
        subject: 'تعذّر تجديد اشتراكك، حدّث وسيلة الدفع',
        title: 'تعذّر تجديد الاشتراك',
        body: lines(`يا ${h}، ماقدرناش نجدد اشتراكك.`, 'حسابك شغال بكل مميزاته لمدة 5 أيام.', `حدّث وسيلة الدفع من هنا: ${pay(c)}`),
      };
    case 'past_due_d3':
      return {
        subject: 'فاضل يومين على انتهاء مهلة التجديد',
        title: 'مهلة التجديد قربت تخلص',
        body: lines(`يا ${h}، اشتراكك لسه ما اتجددش وفاضل يومين على آخر المهلة.`, `جدّده من هنا: ${pay(c)}`),
      };
    case 'past_due_d5':
      return {
        subject: 'آخر يوم في مهلة التجديد',
        title: 'آخر يوم في المهلة',
        body: lines(`يا ${h}، النهاردة آخر يوم في مهلة اشتراكك.`, 'بياناتك هتفضل محفوظة، بس هيتوقف إضافة طلاب ومساعدين جدد.', `جدّد دلوقتي: ${pay(c)}`),
      };
    case 'winback_d7':
      return {
        subject: 'وحشتنا يا ' + h,
        title: 'ارجع كمّل مع مدرّس',
        body: lines(`يا ${h}، حسابك لسه محفوظ بكل بياناته.`, `فعّل اشتراكك ورجّع إضافة الطلاب والمساعدين: ${pay(c)}`),
      };
    case 'winback_d30':
      return {
        subject: 'بياناتك لسه محفوظة عندنا',
        title: 'لسه فاكرينك',
        body: lines(`يا ${h}، بقالك شهر من غير اشتراك، وبياناتك كلها لسه محفوظة.`, `لو حابب ترجع، اختار خطتك من هنا: ${pay(c)}`),
      };
  }
}
