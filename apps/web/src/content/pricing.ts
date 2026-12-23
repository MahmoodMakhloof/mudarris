// Pricing copy and plans (content only: checkout happens in the teacher app).
//
// The plans mirror the API catalogue (apps/api/src/billing/plans.ts: the one place that says what a subscription
// costs and allows); test/content.test.ts fails when the two differ.
//
// OWNER: the page is ready and stays hidden behind `published`. The numbers are the Phase 6 proposal
// (docs/superpowers/specs/2026-12-04-mudarris-growth-design.md section 4: structure approved, numbers still to be
// confirmed with the beta teachers). Set `published: true` once you confirm them; nothing else needs to change.

export type Plan = {
  key: string;
  name: string;
  /** One line on who the plan is for. */
  tagline?: string;
  priceEgpMonthly: number;
  /** Paid once for the year (10 x monthly in the catalogue). */
  priceEgpYearly?: number;
  /** The plan the page points most teachers at. */
  recommended?: boolean;
  highlights: string[];
  limits: { students: number | null; assistants: number };
};

export type PricingContent = {
  published: boolean;
  trialDays: number | null;
  /** What the trial includes, shown next to its length. */
  trialNote?: string;
  plans: Plan[];
  /** What every plan has (plans differ only in their limits). */
  included?: { title: string; items: string[] };
  title: string;
  lead: string;
  /** Lead shown while `published` is false (must not promise a plan shape). */
  leadSoon: string;
  comingSoon: { title: string; body: string; included: string };
  cta: string;
  contact: { label: string; href: string };
  plan: {
    perMonth: string;
    perYear: string;
    /** Joins the monthly and the yearly price: «أو 1,990 ج في السنة». */
    or: string;
    yearlyGift: string;
    currency: string;
    recommended: string;
    studentsUnlimited: string;
    /** «لحد 120 طالب». */
    studentsUpTo: string;
    students: string;
    /** Arabic counts: 1, 2, 3 to 10, and 11 or more take different forms. */
    assistants: { one: string; two: string; few: string; many: string };
    trial: string;
  };
};

export const pricing: PricingContent = {
  published: false,
  trialDays: 30,
  trialNote: 'التجربة بكل إمكانيات باقة «محترف»، ومن غير كارت.',
  plans: [
    {
      key: 'basic',
      name: 'أساسي',
      tagline: 'للمدرس اللي لسه بيبدأ أو مجموعاته قليلة.',
      priceEgpMonthly: 199,
      priceEgpYearly: 1990,
      highlights: [],
      limits: { students: 120, assistants: 1 },
    },
    {
      key: 'pro',
      name: 'محترف',
      tagline: 'لأغلب المدرسين: مجموعات كتير وفريق مساعدين.',
      priceEgpMonthly: 399,
      priceEgpYearly: 3990,
      recommended: true,
      highlights: [],
      limits: { students: 400, assistants: 5 },
    },
    {
      key: 'center',
      name: 'سنتر',
      tagline: 'لفريق كامل وعدد طلاب مفتوح.',
      priceEgpMonthly: 699,
      priceEgpYearly: 6990,
      highlights: [],
      limits: { students: null, assistants: 15 },
    },
  ],
  included: {
    title: 'في كل الباقات',
    items: [
      'حضور بالـQR',
      'فواتير ودفعات جزئية',
      'امتحانات على شبكة السنتر',
      'تطبيق الأسرة لأولياء الأمور مجاناً',
      'صفحتك على مدرِس واستمارة التسجيل',
      'كروت ورسائل جاهزة',
    ],
  },
  title: 'الأسعار',
  lead: 'كل مميزات مدرِس في كل الباقات. الفرق في عدد الطلاب والمساعدين بس.',
  leadSoon: 'ابدأ بمدرِس دلوقتي مجاناً، والأسعار والباقات هتتعلن قريب.',
  comingSoon: {
    title: 'الأسعار هتتعلن قريب. ابدأ دلوقتي مجاناً',
    body: 'بنظبط الباقات عشان تناسب المدرس اللي شغال لوحده ومع مساعدينه. سجّل دلوقتي وجرّب كل حاجة، ولو عندك سؤال كلّمنا.',
    included: 'اللي هتلاقيه من أول يوم',
  },
  cta: 'ابدأ مجاناً',
  // OWNER: confirm the public contact address before launch.
  contact: { label: 'كلّمنا', href: 'mailto:hello@mudarris.online' },
  plan: {
    perMonth: 'في الشهر',
    perYear: 'في السنة',
    or: 'أو',
    yearlyGift: 'شهرين هدية',
    currency: 'ج',
    recommended: 'الأنسب لأغلب المدرسين',
    studentsUnlimited: 'طلاب من غير حد',
    studentsUpTo: 'لحد',
    students: 'طالب',
    assistants: { one: 'مساعد واحد', two: 'مساعدين اتنين', few: 'مساعدين', many: 'مساعد' },
    trial: 'يوم تجربة مجانية',
  },
};
