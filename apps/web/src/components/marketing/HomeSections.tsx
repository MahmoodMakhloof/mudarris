import Link from 'next/link';
import type { ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import type { Accent, HomeContent, TilePoint } from '@/content/home';
import { AppShot } from './AppShot';
import { DemoCta } from './DemoCta';
import { Icon } from './Icons';

// The styles are in marketing.css. The hours of the day are in day/.

export function Hero({ hero }: { hero: HomeContent['hero'] }) {
  return (
    <section data-accent="green" className="md-band md-top" aria-labelledby="hero-title">
      <div className="md-wrap md-top__grid">
        <div>
          <h1 id="hero-title">{hero.title}</h1>
          <p className="md-top__lead">{hero.subtitle}</p>
          <div className="md-top__cta">
            <Button native href="/signup" className="md-cta">
              {hero.primaryCta}
            </Button>
            <Button native href="#features" kind="ghost" className="md-cta">
              {hero.dayCta}
            </Button>
          </div>
          <p className="md-top__note">{hero.note}</p>
        </div>
        <div className="md-top__phone">
          <AppShot shot="home" alt={hero.shotAlt} eager />
          {hero.chips.map((c) => (
            <div key={c.title} data-accent={c.accent} className="md-chip" aria-hidden="true">
              <Icon name={c.icon} size={26} />
              <span>
                {c.title}
                <small>{c.note}</small>
              </span>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}

/** The top band of every other page: its heading, what it says, and (on the feature pages) a picture of the app. */
export function TopBand({ accent, title, lead, shot, children }: { accent: Accent; title: string; lead: string; shot?: { name: string; alt: string }; children?: ReactNode }) {
  const text = (
    <>
      <h1>{title}</h1>
      <p className="md-top__lead">{lead}</p>
      {children && <div className="md-top__cta">{children}</div>}
    </>
  );
  return (
    <div data-accent={accent} className={`md-band md-top ${shot ? 'md-top--page' : 'md-top--plain'}`}>
      {shot ? (
        <div className="md-wrap md-top__grid">
          <div>{text}</div>
          <div className="md-top__phone">
            <AppShot shot={shot.name} alt={shot.alt} eager />
          </div>
        </div>
      ) : (
        <div className="md-wrap">{text}</div>
      )}
    </div>
  );
}

export function Setup({ setup }: { setup: HomeContent['setup'] }) {
  const accents: Accent[] = ['green', 'blue', 'orange'];
  return (
    <section className="md-setup" aria-labelledby="setup-title">
      <div className="md-wrap md-setup__grid">
        <div>
          <h2 id="setup-title">{setup.title}</h2>
          <p className="md-part__lead">{setup.lead}</p>
          <ol>
            {setup.steps.map((s, i) => (
              <li key={s.title}>
                <b data-accent={accents[i]} aria-hidden="true">
                  {i + 1}
                </b>
                <div>
                  <h3>{s.title}</h3>
                  <p>{s.body}</p>
                  {i === 0 && <DemoCta label={setup.demoCta} className="md-setup__demo" />}
                </div>
              </li>
            ))}
          </ol>
        </div>
        <div className="md-setup__phone">
          <AppShot shot="groups" alt={setup.shotAlt} />
        </div>
      </div>
    </section>
  );
}

/** His own page on the web: a band like an hour of the day, without the clock. */
export function OwnPage({ page }: { page: HomeContent['page'] }) {
  return (
    <section data-accent={page.accent} className="md-band md-scene md-own" aria-labelledby="own-title">
      <div className="md-wrap md-own__grid">
        <div>
          <h2 id="own-title">{page.title}</h2>
          <p className="md-scene__body">{page.body}</p>
          <Link href={page.more.href} prefetch={false} className="md-scene__more">
            {page.more.label}
          </Link>
        </div>
        <div className="md-own__phone">
          <AppShot shot="teacher-page" alt={page.shotAlt} />
        </div>
      </div>
    </section>
  );
}

/** Points with a solid tile each. `accent` is a point's own colour; a feature page gives all of them its own. */
export function Tiles({ points, heading: H = 'h3' }: { points: TilePoint[]; heading?: 'h2' | 'h3' }) {
  return (
    <ul className="md-tiles">
      {points.map((t) => (
        <li key={t.title}>
          <span data-accent={t.accent} className="md-tile">
            <Icon name={t.icon} size={32} stroke={1.9} />
          </span>
          <div>
            <H>{t.title}</H>
            <p>{t.body}</p>
          </div>
        </li>
      ))}
    </ul>
  );
}

export function Trust({ trust }: { trust: HomeContent['trust'] }) {
  return (
    <section id="trust" className="md-part md-part--sheet" aria-labelledby="trust-title">
      <div className="md-wrap">
        <h2 id="trust-title">{trust.title}</h2>
        <Tiles points={trust.points} />
      </div>
    </section>
  );
}

export function Faq({ faq }: { faq: HomeContent['faq'] }) {
  return (
    <section className="md-part" aria-labelledby="faq-title">
      <div className="md-wrap md-faq">
        <h2 id="faq-title">{faq.title}</h2>
        <div>
          {faq.items.map((f, i) => (
            <details key={f.q} open={i === 0}>
              <summary>
                {f.q}
                <Icon name="plus" size={26} />
              </summary>
              <p>{f.a}</p>
            </details>
          ))}
        </div>
      </div>
    </section>
  );
}

export function FinalCta({ cta }: { cta: HomeContent['finalCta'] }) {
  return (
    <section data-accent="green" className="md-band md-last" aria-labelledby="final-title">
      <div className="md-wrap">
        <div>
          <h2 id="final-title">{cta.title}</h2>
          <p>{cta.body}</p>
        </div>
        <Button native href="/signup" className="md-cta">
          {cta.cta}
        </Button>
      </div>
    </section>
  );
}
