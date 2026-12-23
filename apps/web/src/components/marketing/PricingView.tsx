import Link from 'next/link';
import type { ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import { KeyNumber } from '@/components/ui/KeyNumber';
import { Pill } from '@/components/ui/Pill';
import type { PricingContent } from '@/content/pricing';
import { TopBand } from './HomeSections';
import { Icon } from './Icons';

/** «مساعد واحد», «مساعدين اتنين», «5 مساعدين», «15 مساعد». */
function assistantsLabel(n: number, t: PricingContent['plan']['assistants']): string {
  if (n === 1) return t.one;
  if (n === 2) return t.two;
  return n <= 10 ? `${n} ${t.few}` : `${n} ${t.many}`;
}

function Check({ children }: { children: ReactNode }) {
  return (
    <li className="flex items-start gap-3">
      <Icon name="check" size={22} className="mt-1 text-primary-text" />
      <span>{children}</span>
    </li>
  );
}

// Content only: a teacher subscribes from the app. Hidden behind `pricing.published` (see content/pricing.ts).
export function PricingView({ pricing }: { pricing: PricingContent }) {
  const t = pricing.plan;
  const live = pricing.published && pricing.plans.length > 0;
  const included = pricing.included && (
    <section aria-labelledby="included-title">
      <h2 id="included-title">{live ? pricing.included.title : pricing.comingSoon.included}</h2>
      <ul className="mt-10 grid gap-x-10 gap-y-5 text-[18px] leading-[1.7] sm:grid-cols-2 lg:grid-cols-3">
        {pricing.included.items.map((item) => (
          <Check key={item}>{item}</Check>
        ))}
      </ul>
    </section>
  );

  if (!live) {
    return (
      <>
        <TopBand accent="green" title={pricing.comingSoon.title} lead={pricing.comingSoon.body}>
          <Button native href="/signup" className="md-cta">
            {pricing.cta}
          </Button>
          <Button href={pricing.contact.href} kind="ghost" className="md-cta">
            {pricing.contact.label}
          </Button>
        </TopBand>
        <div className="md-part">
          <div className="md-wrap">{included}</div>
        </div>
      </>
    );
  }

  return (
    <>
      <TopBand accent="green" title={pricing.title} lead={pricing.lead} />
      <div className="md-part">
        <div className="md-wrap">
          {pricing.trialDays !== null && (
            <p className="mb-10 flex flex-wrap items-center gap-x-4 gap-y-2">
              <Pill tone="soft">{`${pricing.trialDays} ${t.trial}`}</Pill>
              {pricing.trialNote && <span className="text-[16px] leading-[1.7] text-text-muted">{pricing.trialNote}</span>}
            </p>
          )}
          <ul className="grid items-stretch gap-5 md:grid-cols-2 lg:grid-cols-3">
            {pricing.plans.map((plan) => (
              <li
                key={plan.key}
                data-recommended={plan.recommended || undefined}
                className={`md-plan flex flex-col rounded-[28px] border-2 bg-surface p-8 ${plan.recommended ? 'border-primary' : 'border-hairline'}`}
              >
                {/* Side by side (md and up) every card keeps the slot, so the plan names line up across the row. */}
                <p className={`mb-2 md:min-h-7 ${plan.recommended ? '' : 'max-md:hidden'}`}>{plan.recommended && <Pill tone="primary">{t.recommended}</Pill>}</p>
                <h2>{plan.name}</h2>
                {plan.tagline && <p className="mt-1 text-[16px] leading-[1.7] text-text-muted">{plan.tagline}</p>}
                <p className="mt-6 flex items-baseline gap-2">
                  <KeyNumber value={plan.priceEgpMonthly} className="text-[64px] leading-none" />
                  <span className="text-[16px] text-text-muted">{`${t.currency} ${t.perMonth}`}</span>
                </p>
                {plan.priceEgpYearly !== undefined && (
                  <p className="mt-3 text-[15px] leading-[1.7] text-text-muted">
                    {`${t.or} ${plan.priceEgpYearly.toLocaleString('en-US')} ${t.currency} ${t.perYear} · ${t.yearlyGift}`}
                  </p>
                )}
                <ul className="mt-7 mb-8 flex flex-1 flex-col gap-3 text-[17px] leading-[1.7]">
                  <Check>{plan.limits.students === null ? t.studentsUnlimited : `${t.studentsUpTo} ${plan.limits.students} ${t.students}`}</Check>
                  <Check>{assistantsLabel(plan.limits.assistants, t.assistants)}</Check>
                  {plan.highlights.map((h) => (
                    <Check key={h}>{h}</Check>
                  ))}
                </ul>
                <Button native href="/signup" kind={plan.recommended ? 'primary' : 'ghost'} className="md-cta" block>
                  {pricing.cta}
                </Button>
              </li>
            ))}
          </ul>
          <div className="mt-20">{included}</div>
          <p className="mt-10 text-[16px] text-text-muted">
            <Link href={pricing.contact.href} className="inline-flex min-h-11 items-center underline underline-offset-4 hover:text-text">
              {pricing.contact.label}
            </Link>
          </p>
        </div>
      </div>
    </>
  );
}
