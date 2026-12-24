// Words of the pricing page. The plans, their prices, the trial and whether prices show at all are not here: the owner
// sets them in the admin panel (/admin/plans) and the page reads them from the API (lib/site-pricing.ts).

/** A plan on sale, as the page shows it. */
export type SitePlan = {
  code: string;
  name: string;
  /** One line on who the plan is for; may be empty. */
  tagline: string;
  /** The plan the page points most teachers at. */
  recommended: boolean;
  priceMonthEgp: string;
  /** Paid once for the year. */
  priceYearEgp: string;
  students: number | null;
  assistants: number;
};

export type SitePricing = {
  /** The admin's switch. Off: the page says prices are coming, and shows no plan. */
  published: boolean;
  trial: { days: number; planName: string | null };
  /** Cheapest first. */
  plans: SitePlan[];
};

export const pricing = {
  title: 'الأسعار',
  lead: 'كل باقة لمدرس واحد ومساعدينه، وفيها كل المميزات. الفرق في عدد الطلاب والمساعدين بس.',
  /** Lead shown while prices are off (must not promise a plan shape). */
  leadSoon: 'ابدأ بمدرِس دلوقتي مجاناً، والأسعار والباقات هتتعلن قريب.',
  /** What every plan has (plans differ only in their limits). */
  included: {
    title: 'في كل الباقات',
    items: [
      'حضور بالـQR',
      'فواتير ودفعات جزئية',
      'امتحانات على شبكة السنتر',
      'تطبيق العائلة لأولياء الأمور مجاناً',
      'صفحتك على مدرِس واستمارة التسجيل',
      'كروت ورسائل جاهزة',
    ],
  },
  comingSoon: {
    title: 'الأسعار هتتعلن قريب. ابدأ دلوقتي مجاناً',
    body: 'بنظبط الباقات عشان تناسب المدرس اللي شغال لوحده ومع مساعدينه. سجّل دلوقتي وجرّب كل حاجة، ولو عندك سؤال كلّمنا.',
    included: 'اللي هتلاقيه من أول يوم',
  },
  /** The API could not be reached and nothing was kept from before. */
  unavailable: {
    title: 'الأسعار',
    body: 'مش قادرين نعرض الباقات دلوقتي. حدّث الصفحة بعد شوية، أو كلّمنا ونبعتهالك. وتقدر تبدأ وتجرّب مجاناً من دلوقتي.',
  },
  cta: 'ابدأ مجاناً',
  // OWNER: confirm the public contact address before launch.
  contact: { label: 'كلّمنا', href: 'mailto:hello@mudarris.online' },
  plan: {
    perMonth: 'في الشهر',
    perYear: 'في السنة',
    /** Joins the monthly and the yearly price: «أو 1,990 ج في السنة». */
    or: 'أو',
    currency: 'ج',
    recommended: 'الأنسب لأغلب المدرسين',
  },
  trial: {
    /** «30 يوم تجربة مجانية». */
    free: 'تجربة مجانية',
    noCard: 'من غير كارت.',
    /** «بحدود باقة «محترف»، ومن غير كارت.» */
    onPlan: (plan: string) => `بحدود باقة «${plan}»، ومن غير كارت.`,
  },
};
