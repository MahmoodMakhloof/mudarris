// Pricing copy and plans. Billing is Phase 6: this is content only (no checkout).
// OWNER: set `published: true`, `trialDays` and `plans` once prices are decided.

export type Plan = {
  key: string;
  name: string;
  priceEgpMonthly: number;
  highlights: string[];
  limits: { students: number | null; assistants: number };
};

export type PricingContent = {
  published: boolean;
  trialDays: number | null;
  plans: Plan[];
  title: string;
  lead: string;
  /** Lead shown while `published` is false (must not promise a plan shape). */
  leadSoon: string;
  comingSoon: { title: string; body: string };
  cta: string;
  contact: { label: string; href: string };
  plan: { perMonth: string; currency: string; studentsUnlimited: string; students: string; assistants: string; trial: string };
};

export const pricing: PricingContent = {
  published: false,
  trialDays: null as number | null,
  plans: [] as Plan[],
  title: 'الأسعار',
  lead: 'اشتراك واحد واضح، وكل مميزات مدرّس معاك من أول يوم.',
  leadSoon: 'ابدأ بمدرّس دلوقتي مجاناً، والأسعار والباقات هتتعلن قريب.',
  comingSoon: {
    title: 'الأسعار هتتعلن قريب — ابدأ دلوقتي مجاناً',
    body: 'بنظبط الباقات عشان تناسب المدرس اللي شغال لوحده ومع مساعدينه. سجّل دلوقتي وجرّب كل حاجة، ولو عندك سؤال كلّمنا.',
  },
  cta: 'ابدأ مجاناً',
  // OWNER: confirm the public contact address before launch.
  contact: { label: 'كلّمنا', href: 'mailto:hello@mudarris.online' },
  plan: {
    perMonth: 'في الشهر',
    currency: 'ج',
    studentsUnlimited: 'طلاب من غير حد',
    students: 'طالب',
    assistants: 'مساعد',
    trial: 'يوم تجربة مجانية',
  },
};
