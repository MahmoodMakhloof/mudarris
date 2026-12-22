import { Button } from '@/components/ui/Button';
import { GoldNumber } from '@/components/ui/GoldNumber';
import { Logo } from '@/components/ui/Logo';
import { Pill } from '@/components/ui/Pill';
import type { HomeContent } from '@/content/home';
import { DemoCta } from './DemoCta';
import { Icon } from './Icons';

// Layout notes: sizes use w-/h-/max-w- (Tailwind 4.1 emits no logical-size utilities; ruling P5-SIZING). Spacing and
// alignment stay logical (ps/pe/ms/me, text-start).
export const CONTAINER = 'mx-auto w-full max-w-6xl px-4 sm:px-6';
const SECTION = 'py-16 md:py-24';
const H2 = 'font-display text-[28px] leading-[1.3] font-bold md:text-[36px]';
const LEAD = 'mt-3 max-w-2xl text-[16px] leading-[1.8] text-text-muted';
const CTA = 'min-h-12 px-6';

export function Hero({ hero }: { hero: HomeContent['hero'] }) {
  return (
    <section className="md-band-onyx md-hero-glow" aria-labelledby="hero-title">
      <div className={`${CONTAINER} grid items-center gap-12 py-14 md:py-24 lg:grid-cols-[1.15fr_1fr]`}>
        <div>
          {/* On a phone the header wordmark is right above: repeating it only pushes the headline down. */}
          <div className="max-sm:hidden">
            <Logo variant="wordmark" size={44} />
          </div>
          <p className="text-[13px] font-medium text-gold-text sm:mt-8">{hero.eyebrow}</p>
          <h1 id="hero-title" className="mt-3 font-display text-[36px] leading-[1.25] font-bold sm:text-[44px] lg:text-[56px]">
            {hero.title}
          </h1>
          <p className="mt-5 max-w-[40ch] text-[16px] leading-[1.85] text-text-muted md:text-[18px]">{hero.subtitle}</p>
          <div className="mt-8 flex flex-wrap gap-3">
            <Button native href="/signup" className={CTA}>
              {hero.primaryCta}
            </Button>
            <DemoCta label={hero.demoCta} className={CTA} />
          </div>
          <p className="mt-5 text-[13px] text-text-muted">{hero.note}</p>
        </div>
        <HeroPreview preview={hero.preview} />
      </div>
    </section>
  );
}

// An illustration of the teacher app's home (decorative; the copy above carries the message).
function HeroPreview({ preview }: { preview: HomeContent['hero']['preview'] }) {
  return (
    <div aria-hidden="true" className="mx-auto w-full max-w-md">
      <div className="rounded-[var(--md-radius-xxl)] border border-hairline bg-surface p-5 shadow-[var(--md-shadow-raised)] md:p-6">
        <p className="text-[13px] text-text-muted">{preview.label}</p>
        <p className="mt-1 flex items-baseline gap-2">
          <GoldNumber value={preview.amount} className="text-[44px] leading-[1.1]" />
          <span className="font-display text-[20px] text-gold-text">{preview.unit}</span>
        </p>
        <div className="md-progress mt-4">
          <span style={{ width: `${preview.progress}%` }} />
        </div>
        <p className="mt-2 text-[12px] text-text-muted">{preview.progressLabel}</p>
        <ul className="mt-5 flex flex-col gap-3">
          {preview.rows.map((r) => (
            <li key={r.title} className="flex items-center justify-between gap-3 rounded-[var(--md-radius-md)] border border-hairline p-3">
              <span className="min-w-0">
                <span className="block text-[14px] font-semibold">{r.title}</span>
                <span className="block truncate text-[12px] text-text-muted">{r.meta}</span>
              </span>
              <Pill tone="ok">{r.status}</Pill>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}

export function Pillars({ pillars }: { pillars: HomeContent['pillars'] }) {
  return (
    <section className={SECTION} aria-labelledby="pillars-title">
      <div className={CONTAINER}>
        <h2 id="pillars-title" className={H2}>
          {pillars.title}
        </h2>
        <p className={LEAD}>{pillars.lead}</p>
        <ol className="mt-10 grid gap-4 md:grid-cols-3 md:gap-6">
          {pillars.items.map((p, i) => (
            <li key={p.title} className="flex flex-col rounded-card border border-hairline bg-surface p-6 shadow-[var(--md-shadow-card)]">
              <span className="font-display text-[15px] font-bold text-text-muted">{`0${i + 1}`}</span>
              <h3 className="mt-3 font-display text-[22px] leading-[1.35] font-bold">{p.title}</h3>
              <p className="mt-3 flex-1 text-[15px] leading-[1.8] text-text-muted">{p.body}</p>
              <p className="mt-5 border-t border-hairline pt-4 text-[14px] leading-[1.7] font-medium">{p.proof}</p>
            </li>
          ))}
        </ol>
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
        <ul className="mt-10 grid gap-x-8 gap-y-10 sm:grid-cols-2 lg:grid-cols-3">
          {features.items.map((f) => (
            <li key={f.title}>
              <span className="inline-flex size-12 items-center justify-center rounded-[var(--md-radius-md)] border border-hairline bg-bg text-text">
                <Icon name={f.icon} />
              </span>
              <h3 className="mt-4 font-display text-[18px] leading-[1.4] font-bold">{f.title}</h3>
              <p className="mt-2 text-[15px] leading-[1.8] text-text-muted">{f.body}</p>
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
            <li key={s.title} className="flex gap-4 md:flex-col">
              <GoldNumber value={i + 1} className="text-[48px] leading-none" />
              <div>
                <h3 className="font-display text-[20px] leading-[1.4] font-bold">{s.title}</h3>
                <p className="mt-2 text-[15px] leading-[1.8] text-text-muted">{s.body}</p>
              </div>
            </li>
          ))}
        </ol>
      </div>
    </section>
  );
}

export function FamilyShowcase({ family }: { family: HomeContent['familyShowcase'] }) {
  const p = family.preview;
  return (
    <section className="pb-16 md:pb-24" aria-labelledby="family-title">
      <div className={CONTAINER}>
        <div className="md-band-onyx grid items-center gap-10 rounded-[var(--md-radius-xxl)] p-6 sm:p-10 lg:grid-cols-[1.1fr_1fr] lg:p-14">
          <div>
            <Pill tone="gold">{family.eyebrow}</Pill>
            <h2 id="family-title" className={`${H2} mt-4`}>
              {family.title}
            </h2>
            <p className="mt-4 text-[16px] leading-[1.85] text-text-muted">{family.body}</p>
            <ul className="mt-6 flex flex-col gap-3">
              {family.points.map((pt) => (
                <li key={pt} className="flex items-start gap-3 text-[15px] leading-[1.7]">
                  <Icon name="check" size={20} className="mt-[3px] shrink-0 text-gold-text" />
                  <span>{pt}</span>
                </li>
              ))}
            </ul>
          </div>
          {/* Phone mock of the Family app (decorative; the caption says it is an illustration). */}
          <div className="mx-auto w-full max-w-[320px]">
            <div aria-hidden="true" className="rounded-[36px] border border-hairline p-2.5">
              <div className="rounded-[28px] bg-surface p-4">
                <div className="flex items-center justify-between">
                  <span className="font-display text-[18px] font-bold">{p.child}</span>
                  <Pill tone="inverse">{p.teacher}</Pill>
                </div>
                <div className="mt-4 grid grid-cols-2 gap-3">
                  {p.stats.map((s) => (
                    <div key={s.label} className="rounded-[var(--md-radius-md)] border border-hairline p-3">
                      <p className="text-[12px] text-text-muted">{s.label}</p>
                      <GoldNumber value={s.value} className="mt-1 block text-[24px] leading-[1.2]" />
                      <p className="mt-1 text-[11px] text-text-muted">{s.sub}</p>
                    </div>
                  ))}
                </div>
                <div className="mt-3 flex items-center justify-between rounded-[var(--md-radius-md)] border border-hairline p-3">
                  <span>
                    <span className="block text-[12px] text-text-muted">{p.invoice.label}</span>
                    <span className="block font-display text-[18px] font-bold">{p.invoice.amount}</span>
                  </span>
                  <Pill tone="ok">{p.invoice.status}</Pill>
                </div>
                <p className="mt-3 rounded-[var(--md-radius-md)] bg-[color-mix(in_srgb,var(--md-brand-ivory)_8%,transparent)] p-3 text-[13px]">{p.notice}</p>
              </div>
            </div>
          <p className="mt-3 text-center text-[12px] text-text-muted">{p.caption}</p>
          </div>
        </div>
      </div>
    </section>
  );
}

export function Trust({ trust }: { trust: HomeContent['trust'] }) {
  return (
    <section className={`${SECTION} border-y border-hairline bg-surface`} aria-labelledby="trust-title">
      <div className={`${CONTAINER} grid gap-10 lg:grid-cols-[1fr_1.6fr]`}>
        <div>
          <span className="inline-flex size-12 items-center justify-center rounded-[var(--md-radius-md)] border border-hairline bg-bg">
            <Icon name="shield" />
          </span>
          <h2 id="trust-title" className={`${H2} mt-4`}>
            {trust.title}
          </h2>
          <p className={LEAD}>{trust.lead}</p>
        </div>
        <ul className="grid gap-6 sm:grid-cols-2">
          {trust.points.map((t) => (
            <li key={t.title} className="border-s-2 border-hairline ps-4">
              <h3 className="font-display text-[18px] leading-[1.4] font-bold">{t.title}</h3>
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
    <section className={SECTION} aria-labelledby="faq-title">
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
    <section className="pb-16 md:pb-24" aria-labelledby="final-title">
      <div className={CONTAINER}>
        <div className="md-band-onyx md-hero-glow flex flex-col items-center rounded-[var(--md-radius-xxl)] px-6 py-14 text-center md:py-20">
          <Logo variant="icon" size={56} />
          <h2 id="final-title" className={`${H2} mt-6 max-w-xl`}>
            {cta.title}
          </h2>
          <p className="mt-3 max-w-lg text-[16px] leading-[1.8] text-text-muted">{cta.body}</p>
          <Button native href="/signup" className={`${CTA} mt-8`}>
            {cta.cta}
          </Button>
        </div>
      </div>
    </section>
  );
}
