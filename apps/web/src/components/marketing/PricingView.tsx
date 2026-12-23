import Link from 'next/link';
import type { ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import { KeyNumber } from '@/components/ui/KeyNumber';
import { Pill } from '@/components/ui/Pill';
import { pricing, type SitePricing } from '@/content/pricing';
import { assistantsLabel, egpNumber, studentsLabel, yearlyGift } from '@/lib/plan-labels';
import { TopBand } from './HomeSections';
import { Icon } from './Icons';

function Check({ children }: { children: ReactNode }) {
  return (
    <li className="flex items-start gap-3">
      <Icon name="check" size={22} className="mt-1 text-primary-text" />
      <span>{children}</span>
    </li>
  );
}

/** «7 أيام», «30 يوم». */
const days = (n: number) => `${n} ${n <= 10 ? 'أيام' : 'يوم'}`;

/** One plan alone should not stretch across the page, and four read better two by two. */
const COLUMNS: Record<number, string> = { 1: 'max-w-md', 2: 'max-w-4xl md:grid-cols-2', 4: 'md:grid-cols-2' };

function Included({ title }: { title: string }) {
  return (
    <section aria-labelledby="included-title">
      <h2 id="included-title">{title}</h2>
      <ul className="mt-10 grid gap-x-10 gap-y-5 text-[18px] leading-[1.7] sm:grid-cols-2 lg:grid-cols-3">
        {pricing.included.items.map((item) => (
          <Check key={item}>{item}</Check>
        ))}
      </ul>
    </section>
  );
}

/**
 * A teacher subscribes from the app; this page only shows what the admin set. `data` null: the API is unreachable.
 * Prices off (or no plan on sale): the coming-soon page.
 */
export function PricingView({ data }: { data: SitePricing | null }) {
  const t = pricing.plan;
  if (!data?.published || data.plans.length === 0) {
    const say = data ? pricing.comingSoon : pricing.unavailable;
    return (
      <>
        <TopBand accent="green" title={say.title} lead={say.body}>
          <Button native href="/signup" className="md-cta">
            {pricing.cta}
          </Button>
          <Button href={pricing.contact.href} kind="ghost" className="md-cta">
            {pricing.contact.label}
          </Button>
        </TopBand>
        <div className="md-part">
          <div className="md-wrap">
            <Included title={pricing.comingSoon.included} />
          </div>
        </div>
      </>
    );
  }

  const { plans, trial } = data;
  return (
    <>
      <TopBand accent="green" title={pricing.title} lead={pricing.lead} />
      <div className="md-part">
        <div className="md-wrap">
          <p className="mb-10 flex flex-wrap items-center gap-x-4 gap-y-2">
            <Pill tone="soft">{`${days(trial.days)} ${pricing.trial.free}`}</Pill>
            <span className="text-[16px] leading-[1.7] text-text-muted">{trial.planName ? pricing.trial.onPlan(trial.planName) : pricing.trial.noCard}</span>
          </p>
          {/* Each part of a card is a row they all share, so names, prices and buttons line up whatever the admin wrote. */}
          <ul className={`grid gap-x-5 ${COLUMNS[plans.length] ?? 'md:grid-cols-2 lg:grid-cols-3'}`}>
            {plans.map((plan) => {
              const gift = yearlyGift(plan.priceMonthEgp, plan.priceYearEgp);
              return (
                <li
                  key={plan.code}
                  data-recommended={plan.recommended || undefined}
                  className={`md-plan row-span-7 mb-5 grid grid-rows-subgrid rounded-[28px] border-2 bg-surface p-8 ${plan.recommended ? 'border-primary' : 'border-hairline'}`}
                >
                  <div>
                    {plan.recommended && (
                      <p className="mb-2">
                        <Pill tone="primary">{t.recommended}</Pill>
                      </p>
                    )}
                  </div>
                  <h2>{plan.name}</h2>
                  <div>{plan.tagline && <p className="mt-1 text-[16px] leading-[1.7] text-text-muted">{plan.tagline}</p>}</div>
                  <p className="mt-6 flex flex-wrap items-baseline gap-2">
                    <KeyNumber value={egpNumber(plan.priceMonthEgp)} className="text-[64px] leading-none" />
                    <span className="text-[16px] text-text-muted">{`${t.currency} ${t.perMonth}`}</span>
                  </p>
                  <p className="mt-3 text-[15px] leading-[1.7] text-text-muted">
                    {`${t.or} ${egpNumber(plan.priceYearEgp)} ${t.currency} ${t.perYear}${gift ? ` · ${gift}` : ''}`}
                  </p>
                  <ul className="mt-7 mb-8 flex flex-col gap-3 text-[17px] leading-[1.7]">
                    <Check>{studentsLabel(plan.students)}</Check>
                    <Check>{assistantsLabel(plan.assistants)}</Check>
                  </ul>
                  <Button native href="/signup" kind={plan.recommended ? 'primary' : 'ghost'} className="md-cta" block>
                    {pricing.cta}
                  </Button>
                </li>
              );
            })}
          </ul>
          <div className="mt-[60px]">
            <Included title={pricing.included.title} />
          </div>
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
