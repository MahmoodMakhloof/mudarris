import Link from 'next/link';
import { Button } from '@/components/ui/Button';
import { KeyNumber } from '@/components/ui/KeyNumber';
import type { HomeContent } from '@/content/home';
import { AppShot, Tile, sectionTint } from './AppShot';
import { AttendanceDemo } from './AttendanceDemo';
import { DemoCta } from './DemoCta';
import { Icon } from './Icons';

// Layout notes: sizes use w-/h-/max-w- (Tailwind 4.1 emits no logical-size utilities; ruling P5-SIZING). Spacing and
// alignment stay logical (ps/pe/ms/me, text-start).
export const CONTAINER = 'mx-auto w-full max-w-6xl px-4 sm:px-6';
const SECTION = 'py-16 md:py-24';
const H2 = 'text-[28px] leading-[1.35] font-bold text-balance md:text-[38px]';
const LEAD = 'mt-3 max-w-2xl text-[16px] leading-[1.8] text-text-muted md:text-[17px]';
const CTA = 'min-h-12 px-6';

export function Points({ items }: { items: string[] }) {
  return (
    <ul className="mt-6 flex flex-col gap-3">
      {items.map((p) => (
        <li key={p} className="flex items-start gap-3 text-[15px] leading-[1.7] md:text-[16px]">
          <Icon name="check" size={20} className="mt-[3px] shrink-0 text-ok" />
          <span>{p}</span>
        </li>
      ))}
    </ul>
  );
}

export function Hero({ hero }: { hero: HomeContent['hero'] }) {
  return (
    <section className="overflow-hidden" aria-labelledby="hero-title">
      <div className={`${CONTAINER} grid items-center gap-12 pt-10 pb-16 md:pt-16 md:pb-24 lg:grid-cols-[1.1fr_1fr]`}>
        <div>
          <h1 id="hero-title" className="text-[36px] leading-[1.3] font-bold text-balance sm:text-[46px] lg:text-[56px]">
            {hero.title}
          </h1>
          <p className="mt-5 max-w-[46ch] text-[16px] leading-[1.85] text-text-muted md:text-[18px]">{hero.subtitle}</p>
          <div className="mt-8 flex flex-wrap gap-3">
            <Button native href="/signup" className={CTA}>
              {hero.primaryCta}
            </Button>
            <DemoCta label={hero.demoCta} className={CTA} />
          </div>
          <ul className="mt-7 flex flex-wrap gap-x-6 gap-y-2 text-[14px] font-medium">
            {hero.facts.map((f) => (
              <li key={f} className="inline-flex items-center gap-2">
                <Icon name="check" size={18} className="text-ok" />
                {f}
              </li>
            ))}
          </ul>
        </div>
        <div className="md-pair mx-auto w-full max-w-[460px]">
          <div className="md-pair__back">
            <AppShot shot="family-home" alt={hero.familyAlt} eager />
          </div>
          <div className="md-pair__front">
            <AppShot shot="home" alt={hero.shotAlt} eager />
          </div>
        </div>
      </div>
    </section>
  );
}

export function LiveAttendance({ live }: { live: HomeContent['live'] }) {
  return (
    <section className={`${SECTION} border-y border-hairline bg-surface`} aria-labelledby="live-title">
      <div className={`${CONTAINER} grid items-center gap-10 lg:grid-cols-[1fr_1.1fr]`}>
        <div>
          <h2 id="live-title" className={H2}>
            {live.title}
          </h2>
          <p className={LEAD}>{live.lead}</p>
        </div>
        <AttendanceDemo live={live} />
      </div>
    </section>
  );
}

export function Showcase({ showcase }: { showcase: HomeContent['showcase'] }) {
  return (
    <section className={SECTION} aria-labelledby="showcase-title">
      <div className={CONTAINER}>
        <h2 id="showcase-title" className={H2}>
          {showcase.title}
        </h2>
        <p className={LEAD}>{showcase.lead}</p>
        <div className="mt-10 grid gap-6">
          {showcase.items.map((s, i) => (
            <article key={s.title} className="grid items-center gap-8 overflow-hidden rounded-[var(--md-radius-xxl)] px-6 pt-8 md:grid-cols-2 md:gap-12 md:px-14 md:pt-0" style={{ background: sectionTint(s.section).background }}>
              <div className={`md:py-14 ${i % 2 ? 'md:order-last' : ''}`}>
                <h3 className="text-[24px] leading-[1.4] font-bold md:text-[30px]">{s.title}</h3>
                <p className="mt-3 text-[16px] leading-[1.85]">{s.body}</p>
                <Points items={s.points} />
                <Link href={s.href} className="mt-6 inline-flex min-h-11 items-center font-semibold underline underline-offset-4" style={{ color: `var(--md-${s.section})` }}>
                  {showcase.more}
                  <span className="sr-only">: {s.title}</span>
                </Link>
              </div>
              {/* The phone is cut by the card's bottom edge: the top of each screen is what the text is about. */}
              <div className="mx-auto h-[380px] w-full max-w-[280px] md:h-[500px] md:max-w-[300px] md:pt-12">
                <AppShot shot={s.shot} alt={s.alt} />
              </div>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}

export function Features({ features }: { features: HomeContent['features'] }) {
  return (
    <section id="features" className={`${SECTION} scroll-mt-4 border-y border-hairline bg-surface`} aria-labelledby="features-title">
      <div className={CONTAINER}>
        <h2 id="features-title" className={H2}>
          {features.title}
        </h2>
        <p className={LEAD}>{features.lead}</p>
        <ul className="mt-10 grid gap-x-10 gap-y-9 sm:grid-cols-2 lg:grid-cols-3">
          {features.items.map((f) => (
            <li key={f.title} className="flex gap-4">
              <Tile section={f.section}>
                <Icon name={f.icon} />
              </Tile>
              <div>
                <h3 className="text-[18px] leading-[1.4] font-bold">{f.title}</h3>
                <p className="mt-1.5 text-[15px] leading-[1.8] text-text-muted">{f.body}</p>
              </div>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

export function Steps({ steps }: { steps: HomeContent['steps'] }) {
  return (
    <section className={SECTION} aria-labelledby="steps-title">
      <div className={CONTAINER}>
        <h2 id="steps-title" className={H2}>
          {steps.title}
        </h2>
        <ol className="mt-10 grid gap-8 md:grid-cols-3">
          {steps.items.map((s, i) => (
            <li key={s.title} className="flex gap-4">
              <span className="inline-flex size-12 shrink-0 items-center justify-center rounded-md bg-primary text-[22px] text-on-primary">
                <KeyNumber value={i + 1} />
              </span>
              <div>
                <h3 className="text-[19px] leading-[1.4] font-bold">{s.title}</h3>
                <p className="mt-1.5 text-[15px] leading-[1.8] text-text-muted">{s.body}</p>
              </div>
            </li>
          ))}
        </ol>
      </div>
    </section>
  );
}

export function FamilyShowcase({ family }: { family: HomeContent['family'] }) {
  return (
    <section className={`${SECTION} border-y border-hairline bg-surface`} aria-labelledby="family-title">
      <div className={`${CONTAINER} grid items-center gap-12 lg:grid-cols-[1.1fr_1fr]`}>
        <div>
          <h2 id="family-title" className={H2}>
            {family.title}
          </h2>
          <p className={LEAD}>{family.body}</p>
          <Points items={family.points} />
          <Link href="/features/family-app" className="mt-6 inline-flex min-h-11 items-center font-semibold text-primary-text underline underline-offset-4">
            {family.more}
          </Link>
        </div>
        <AppShot shot="family-home" alt={family.alt} className="mx-auto w-full max-w-[290px]" />
      </div>
    </section>
  );
}

export function Trust({ trust }: { trust: HomeContent['trust'] }) {
  return (
    <section className={SECTION} aria-labelledby="trust-title">
      <div className={`${CONTAINER} grid gap-10 lg:grid-cols-[1fr_1.7fr]`}>
        <div>
          <Tile section="attendance">
            <Icon name="shield" />
          </Tile>
          <h2 id="trust-title" className={`${H2} mt-4`}>
            {trust.title}
          </h2>
          <p className={LEAD}>{trust.lead}</p>
        </div>
        <ul className="grid gap-x-10 gap-y-8 sm:grid-cols-2">
          {trust.points.map((t) => (
            <li key={t.title}>
              <h3 className="text-[18px] leading-[1.4] font-bold">{t.title}</h3>
              <p className="mt-2 text-[15px] leading-[1.8] text-text-muted">{t.body}</p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

export function Faq({ faq }: { faq: HomeContent['faq'] }) {
  return (
    <section className={`${SECTION} border-t border-hairline bg-surface`} aria-labelledby="faq-title">
      <div className="mx-auto w-full max-w-3xl px-4 sm:px-6">
        <h2 id="faq-title" className={H2}>
          {faq.title}
        </h2>
        <div className="md-faq mt-8 border-t border-hairline">
          {faq.items.map((f) => (
            <details key={f.q} className="group border-b border-hairline">
              <summary className="flex cursor-pointer items-center justify-between gap-4 py-5 text-[16px] font-semibold focus-visible:outline-2 focus-visible:outline-focus">
                {f.q}
                <Icon name="plus" size={20} className="shrink-0 text-text-muted transition-transform group-open:rotate-45" />
              </summary>
              <p className="pb-5 text-[15px] leading-[1.85] text-text-muted">{f.a}</p>
            </details>
          ))}
        </div>
      </div>
    </section>
  );
}

export function FinalCta({ cta }: { cta: HomeContent['finalCta'] }) {
  return (
    <section className="md-band-green" aria-labelledby="final-title">
      <div className={`${CONTAINER} flex flex-wrap items-center justify-between gap-8 py-14 md:py-20`}>
        <div>
          <h2 id="final-title" className={H2}>
            {cta.title}
          </h2>
          <p className={LEAD}>{cta.body}</p>
        </div>
        <Button native href="/signup" className="min-h-13 px-8 text-[17px]">
          {cta.cta}
        </Button>
      </div>
    </section>
  );
}
