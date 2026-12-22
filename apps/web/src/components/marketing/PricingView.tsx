import Link from 'next/link';
import type { ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import { GoldNumber } from '@/components/ui/GoldNumber';
import { Pill } from '@/components/ui/Pill';
import type { PricingContent } from '@/content/pricing';
import { CONTAINER } from './HomeSections';
import { Icon } from './Icons';

const CTA = 'min-h-12 px-6';

/** «مساعد واحد», «مساعدين اتنين», «5 مساعدين», «15 مساعد». */
function assistantsLabel(n: number, t: PricingContent['plan']['assistants']): string {
  if (n === 1) return t.one;
  if (n === 2) return t.two;
  return n <= 10 ? `${n} ${t.few}` : `${n} ${t.many}`;
}

function Check({ children }: { children: ReactNode }) {
  return (
    <li className="flex gap-2">
      <Icon name="check" size={20} className="shrink-0 text-gold-text" />
      <span>{children}</span>
    </li>
  );
}

// Content only: a teacher subscribes from the app. Hidden behind `pricing.published` (see content/pricing.ts).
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
            <p className="mt-6 flex flex-wrap items-center gap-x-3 gap-y-2">
              <Pill tone="goldOutline">{`${pricing.trialDays} ${t.trial}`}</Pill>
              {pricing.trialNote && <span className="text-[14px] leading-[1.7] text-text-muted">{pricing.trialNote}</span>}
            </p>
          )}
          <ul className="mt-10 grid items-stretch gap-5 md:grid-cols-2 lg:grid-cols-3">
            {pricing.plans.map((plan) => (
              <li
                key={plan.key}
                data-recommended={plan.recommended || undefined}
                className={`flex flex-col rounded-card border bg-surface p-6 shadow-[var(--md-shadow-card)] ${plan.recommended ? 'border-gold' : 'border-hairline'}`}
              >
                {/* Side by side (md and up) every card keeps the slot, so the plan names line up across the row. */}
                <p className={`mb-2 md:min-h-7 ${plan.recommended ? '' : 'max-md:hidden'}`}>{plan.recommended && <Pill tone="gold">{t.recommended}</Pill>}</p>
                <h2 className="font-display text-[22px] font-bold">{plan.name}</h2>
                {plan.tagline && <p className="mt-1 text-[14px] leading-[1.7] text-text-muted">{plan.tagline}</p>}
                <p className="mt-5 flex items-baseline gap-2">
                  <GoldNumber value={plan.priceEgpMonthly} className="text-[44px] leading-none" />
                  <span className="text-[14px] text-text-muted">{`${t.currency} ${t.perMonth}`}</span>
                </p>
                {plan.priceEgpYearly !== undefined && (
                  <p className="mt-2 text-[13px] leading-[1.7] text-text-muted">
                    {`${t.or} ${plan.priceEgpYearly.toLocaleString('en-US')} ${t.currency} ${t.perYear} · ${t.yearlyGift}`}
                  </p>
                )}
                <ul className="mt-6 flex flex-1 flex-col gap-3 text-[15px]">
                  <Check>{plan.limits.students === null ? t.studentsUnlimited : `${t.studentsUpTo} ${plan.limits.students} ${t.students}`}</Check>
                  <Check>{assistantsLabel(plan.limits.assistants, t.assistants)}</Check>
                  {plan.highlights.map((h) => (
                    <Check key={h}>{h}</Check>
                  ))}
                </ul>
                <Button native href="/signup" kind={plan.recommended ? 'primary' : 'ghost'} className={`${CTA} mt-6`} block>
                  {pricing.cta}
                </Button>
              </li>
            ))}
          </ul>
          {pricing.included && (
            <section className="mt-8 rounded-card border border-hairline bg-surface p-6" aria-labelledby="included-title">
              <h2 id="included-title" className="font-display text-[20px] font-bold">
                {pricing.included.title}
              </h2>
              <ul className="mt-4 grid gap-3 text-[15px] sm:grid-cols-2 lg:grid-cols-3">
                {pricing.included.items.map((item) => (
                  <Check key={item}>{item}</Check>
                ))}
              </ul>
            </section>
          )}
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
