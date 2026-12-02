import Link from 'next/link';
import { Button } from '@/components/ui/Button';
import { GoldNumber } from '@/components/ui/GoldNumber';
import { Pill } from '@/components/ui/Pill';
import type { PricingContent } from '@/content/pricing';
import { CONTAINER } from './HomeSections';
import { Icon } from './Icons';

const CTA = 'min-h-12 px-6';

// Content only: no checkout until Phase 6.
export function PricingView({ pricing }: { pricing: PricingContent }) {
  const t = pricing.plan;
  const live = pricing.published && pricing.plans.length > 0;
  return (
    <div className={`${CONTAINER} py-14 md:py-20`}>
      <h1 className="font-display text-[34px] leading-[1.25] font-bold md:text-[44px]">{pricing.title}</h1>
      <p className="mt-3 max-w-2xl text-[16px] leading-[1.8] text-text-muted">{live ? pricing.lead : pricing.leadSoon}</p>

      {!live ? (
        <section className="md-band-onyx md-hero-glow mt-10 rounded-[var(--md-radius-xxl)] px-6 py-12 text-center md:py-16" aria-labelledby="soon-title">
          <h2 id="soon-title" className="mx-auto max-w-xl font-display text-[26px] leading-[1.4] font-bold md:text-[32px]">
            {pricing.comingSoon.title}
          </h2>
          <p className="mx-auto mt-4 max-w-lg text-[16px] leading-[1.8] text-text-muted">{pricing.comingSoon.body}</p>
          <div className="mt-8 flex flex-wrap justify-center gap-3">
            <Button native href="/signup" className={CTA}>
              {pricing.cta}
            </Button>
            <Button href={pricing.contact.href} kind="ghost" className={CTA}>
              {pricing.contact.label}
            </Button>
          </div>
        </section>
      ) : (
        <>
          {pricing.trialDays !== null && (
            <p className="mt-6">
              <Pill tone="goldOutline">{`${pricing.trialDays} ${t.trial}`}</Pill>
            </p>
          )}
          <ul className="mt-10 grid gap-5 md:grid-cols-2 lg:grid-cols-3">
            {pricing.plans.map((plan) => (
              <li key={plan.key} className="flex flex-col rounded-card border border-hairline bg-surface p-6 shadow-[var(--md-shadow-card)]">
                <h2 className="font-display text-[22px] font-bold">{plan.name}</h2>
                <p className="mt-4 flex items-baseline gap-2">
                  <GoldNumber value={plan.priceEgpMonthly} className="text-[44px] leading-none" />
                  <span className="text-[14px] text-text-muted">{`${t.currency} ${t.perMonth}`}</span>
                </p>
                <ul className="mt-6 flex flex-1 flex-col gap-3 text-[15px]">
                  <li className="flex gap-2">
                    <Icon name="check" size={20} className="shrink-0 text-gold-text" />
                    {plan.limits.students === null ? t.studentsUnlimited : `${plan.limits.students} ${t.students}`}
                  </li>
                  <li className="flex gap-2">
                    <Icon name="check" size={20} className="shrink-0 text-gold-text" />
                    {`${plan.limits.assistants} ${t.assistants}`}
                  </li>
                  {plan.highlights.map((h) => (
                    <li key={h} className="flex gap-2">
                      <Icon name="check" size={20} className="shrink-0 text-gold-text" />
                      {h}
                    </li>
                  ))}
                </ul>
                <Button native href="/signup" className={`${CTA} mt-6`} block>
                  {pricing.cta}
                </Button>
              </li>
            ))}
          </ul>
          <p className="mt-8 text-[14px] text-text-muted">
            <Link href={pricing.contact.href} className="underline underline-offset-4 hover:text-text">
              {pricing.contact.label}
            </Link>
          </p>
        </>
      )}
    </div>
  );
}
