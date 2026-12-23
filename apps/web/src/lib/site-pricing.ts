// The pricing page's data: the plans on sale, the trial and the «الأسعار على الموقع» switch, as the admin set them.
import 'server-only';
import type { SitePricing } from '@/content/pricing';
import { serverGet } from './api-server';

/** Dropped by /web-api/revalidate/pricing when an admin saves, so the page changes at once. */
export const PRICING_TAG = 'pricing';

type PlansResponse = {
  plans: { code: string; nameAr: string; tagline: string; recommended: boolean; priceMonthEgp: string; priceYearEgp: string; maxStudents: number | null; maxAssistants: number }[];
  trial: { days: number; planName: string | null };
  pricesPublic: boolean;
};

/** Null only when the API is down and Next holds no earlier answer (it keeps serving the last good one otherwise). */
export async function sitePricing(): Promise<SitePricing | null> {
  try {
    const r = await serverGet<PlansResponse>('/billing/plans', { revalidate: 300, tags: [PRICING_TAG] });
    return {
      published: r.pricesPublic,
      trial: r.trial,
      plans: r.plans.map((p) => ({
        code: p.code,
        name: p.nameAr,
        tagline: p.tagline,
        recommended: p.recommended,
        priceMonthEgp: p.priceMonthEgp,
        priceYearEgp: p.priceYearEgp,
        students: p.maxStudents,
        assistants: p.maxAssistants,
      })),
    };
  } catch {
    return null;
  }
}
