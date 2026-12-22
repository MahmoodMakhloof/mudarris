import Link from 'next/link';
import type { ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import { Logo } from '@/components/ui/Logo';
import { Pill } from '@/components/ui/Pill';
import { formatSlot, gradeLabel, platformLabel, type Honorific } from '@/lib/labels';
import { safeHttpUrl, teacherName, teacherNoun, willContact, type PublicPage, type PublicScheduleGroup } from '@/lib/page-model';

// The public teacher page (layout: docs/brand/screens/teacher-page.html). Server-rendered; the only client island is
// the register Button (a native <a>, P5-CSP-NAV).
// The teacher accent is a fill only (P0-ACCENT): cover band, monogram, CTA and tinted pills; never text or a border.
// `preview` (the editor, Task 14) renders every link inert.

const ABOUT: Record<Honorific, string> = { mister: 'عن المستر', ustaz: 'عن الأستاذ', miss: 'عن المس', ustaza: 'عن الأستاذة' };

/** wa.me wants the international number without +: 01012345678 -> 201012345678. */
export function waNumber(phone: string): string | null {
  const d = phone.replace(/\D/g, '');
  if (/^01\d{9}$/.test(d)) return '20' + d.slice(1);
  if (/^201\d{9}$/.test(d)) return d;
  return null;
}

const CTA_CLASS =
  'inline-flex min-h-12 w-full items-center justify-center gap-2 px-5 rounded-md bg-accent text-on-accent ' +
  'font-ui text-[15px] leading-[1.6] font-semibold no-underline ' +
  'focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus';

/** «سجّل دلوقتي»: a native Button (plain <a>, document navigation, P5-CSP-NAV) in the teacher accent; inert in preview. */
function RegisterCta({ href, preview }: { href: string; preview?: boolean }) {
  if (preview) return <span className={CTA_CLASS}>سجّل دلوقتي</span>;
  return (
    <Button native href={href} kind="accent" block>
      سجّل دلوقتي
    </Button>
  );
}

/** An anchor, or an inert span in preview. External links get rel/target. Plain <a>: no client-side navigation. */
function A({ href, preview, external, className, label, children }: { href: string; preview?: boolean; external?: boolean; className?: string; label?: string; children: ReactNode }) {
  if (preview) return <span className={className} aria-label={label}>{children}</span>;
  return (
    <a href={href} className={className} aria-label={label} {...(external ? { rel: 'me noopener', target: '_blank' } : {})}>
      {children}
    </a>
  );
}

function slotPlace(g: PublicScheduleGroup): string {
  if (g.isOnline) return 'أونلاين';
  const places = [...new Set(g.slots.map((s) => s.location?.trim()).filter((x): x is string => !!x))];
  return places.length ? places.join('، ') : '—';
}

function Schedule({ groups }: { groups: PublicScheduleGroup[] }) {
  return (
    <section className="md-tp-card" aria-labelledby="tp-sched">
      <h2 className="md-tp-h" id="tp-sched">مواعيد المجموعات</h2>
      <table className="md-tp-sched max-md:hidden">
        <thead>
          <tr>
            <th scope="col">المجموعة</th>
            <th scope="col">الميعاد</th>
            <th scope="col">المكان</th>
          </tr>
        </thead>
        <tbody>
          {groups.map((g, i) => (
            <tr key={i}>
              <td>{g.name}</td>
              <td>
                {g.slots.map((s, j) => {
                  const f = formatSlot(s);
                  return (
                    <span key={j} className="block">
                      {f.day} <span className="md-tp-sub">{f.range}</span>
                    </span>
                  );
                })}
              </td>
              <td>{slotPlace(g)}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <ul className="grid gap-3 md:hidden">
        {groups.map((g, i) => (
          <li key={i} className="rounded-md border border-hairline p-3">
            <p className="font-semibold">{g.name}</p>
            {g.slots.map((s, j) => {
              const f = formatSlot(s);
              return (
                <p key={j} className="text-[13px]">
                  {f.day} <span className="md-tp-sub">{f.range}</span>
                </p>
              );
            })}
            <p className="text-[12px] text-text-muted">{slotPlace(g)}</p>
          </li>
        ))}
      </ul>
    </section>
  );
}

function Icon({ children }: { children: ReactNode }) {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" className="size-5">
      {children}
    </svg>
  );
}

const ICONS: Record<string, ReactNode> = {
  whatsapp: (
    <Icon>
      <path d="M4 20l1.3-4A8 8 0 1 1 8 18.7z" />
      <path d="M9 9.5c0 3 2.5 5.5 5.5 5.5l1-1.5-2-1-1 1a4 4 0 0 1-2-2l1-1-1-2z" />
    </Icon>
  ),
  tel: (
    <Icon>
      <path d="M6.5 3.5l3 .5 1.5 4-2 1.5a11 11 0 0 0 5.5 5.5l1.5-2 4 1.5.5 3c0 1-1 2-2 2C10 19.5 4.5 14 4.5 5.5c0-1 1-2 2-2z" />
    </Icon>
  ),
  facebook: (
    <Icon>
      <path d="M14 21v-8h3l.5-3.5H14V7.5c0-1 .4-1.7 1.8-1.7H18V2.7A22 22 0 0 0 15.3 2.5C12.7 2.5 11 4 11 7v2.5H8V13h3v8" />
    </Icon>
  ),
  youtube: (
    <Icon>
      <rect x="2.5" y="5.5" width="19" height="13" rx="4" />
      <path d="M10 9l5 3-5 3z" />
    </Icon>
  ),
  tiktok: (
    <Icon>
      <path d="M14 3v11.5a3.5 3.5 0 1 1-3.5-3.5M14 3c.5 2.5 2.5 4.5 5 4.8" />
    </Icon>
  ),
  link: (
    <Icon>
      <path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1" />
      <path d="M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1" />
    </Icon>
  ),
};

export type Contact = { key: string; href: string; label: string; icon: ReactNode; external: boolean };

export function contacts(p: PublicPage): Contact[] {
  const out: Contact[] = [];
  const wa = p.contactPhone ? waNumber(p.contactPhone) : null;
  if (wa) out.push({ key: 'wa', href: `https://wa.me/${wa}`, label: 'واتساب', icon: ICONS.whatsapp, external: true });
  if (p.contactPhone && /^\+?\d{6,15}$/.test(p.contactPhone.replace(/[\s-]/g, '')))
    out.push({ key: 'tel', href: `tel:${p.contactPhone.replace(/[\s-]/g, '')}`, label: 'اتصال', icon: ICONS.tel, external: false });
  p.links.forEach((l, i) => {
    const url = safeHttpUrl(l.url);
    if (!url) return;
    out.push({ key: `l${i}`, href: url, label: platformLabel(l.platform) ?? 'رابط', icon: ICONS[l.platform] ?? ICONS.link, external: true });
  });
  return out;
}

export function TeacherPageView({ page, preview = false }: { page: PublicPage; preview?: boolean }) {
  const name = teacherName(page);
  const grades = page.gradesTaught.map(gradeLabel).filter((g): g is string => g !== null);
  const links = contacts(page);
  const groups = page.schedule.filter((g) => g.slots.length > 0);
  const register = `/${page.slug}/register`;
  const monogram = Array.from(page.displayName.trim())[0] ?? '';

  return (
    <main data-accent={page.accent} className="md-tp flex min-h-dvh flex-col bg-bg text-text">
      {page.coverUrl ? (
        // eslint-disable-next-line @next/next/no-img-element -- same-origin API media, already versioned and sized
        <img src={page.coverUrl} alt="" className="md-tp-cover object-cover" />
      ) : (
        <div className="md-tp-cover md-tp-cover--fill" aria-hidden="true" />
      )}

      <div className="mx-auto w-full max-w-[1120px] px-4">
        <header className="md-tp-hero">
          {page.logoUrl ? (
            // eslint-disable-next-line @next/next/no-img-element -- same-origin API media
            <img src={page.logoUrl} alt={`لوجو ${name}`} width={96} height={96} className="md-tp-logo object-cover" />
          ) : (
            <span className="md-tp-logo md-tp-logo--mono font-display" data-monogram aria-hidden="true">
              {monogram}
            </span>
          )}
          <div className="md-tp-hero-text">
            {page.subjects[0] && <p className="text-[13px] font-medium text-text-muted">{teacherNoun(page.gender)} {page.subjects.join(' و')}</p>}
            <h1 className="font-display text-[30px] leading-[1.25] font-bold md:text-[40px]">{name}</h1>
            {page.slogan && <p className="md-tp-slogan text-[15px] text-text-muted">{page.slogan}</p>}
            <div className="md-tp-pills">
              {page.subjects.map((s, i) => (
                <span key={`${i}-${s}`} className="md-tp-pill-accent">
                  {s}
                </span>
              ))}
              {grades.map((g, i) => (
                <Pill key={`${i}-${g}`}>{g}</Pill>
              ))}
            </div>
          </div>
        </header>

        <div className="md-tp-grid">
          <div className="grid gap-4">
            {groups.length > 0 && <Schedule groups={groups} />}
            {page.bio && (
              <section className="md-tp-card" aria-labelledby="tp-about">
                <h2 className="md-tp-h" id="tp-about">{ABOUT[page.honorific] ?? 'نبذة'}</h2>
                <p className="text-[15px] leading-[1.6] whitespace-pre-line text-text-muted">{page.bio}</p>
              </section>
            )}
          </div>
          <div className="grid content-start gap-4">
            {links.length > 0 && (
              <section className="md-tp-card" aria-labelledby="tp-contact">
                <h2 className="md-tp-h" id="tp-contact">تواصل معانا</h2>
                <div className="md-tp-contacts">
                  {links.map((c) => (
                    <A key={c.key} href={c.href} preview={preview} external={c.external} className="md-tp-contact">
                      <span className="md-tp-contact__ico">{c.icon}</span>
                      {c.label}
                    </A>
                  ))}
                </div>
              </section>
            )}
            {page.registrationOpen && (
              <section className="md-tp-card max-md:hidden" aria-labelledby="tp-reg">
                <h2 className="md-tp-h" id="tp-reg">التسجيل مفتوح</h2>
                <p className="mb-4 text-[13px] text-text-muted">املا الاستمارة و{willContact(page.gender)} المجموعة والميعاد.</p>
                {/* A full document navigation, never next/link: /<slug>/register has its own CSP (ruling P5-CSP-NAV). */}
                <RegisterCta href={register} preview={preview} />
              </section>
            )}
          </div>
        </div>
      </div>

      <footer className="md-tp-foot">
        <span>صفحة على مدرّس</span>
        {preview ? (
          <Logo size={26} />
        ) : (
          <Link href="/" aria-label="مدرّس" className="inline-flex">
            <Logo size={26} />
          </Link>
        )}
      </footer>

      {page.registrationOpen && (
        <div className="md-tp-sticky md:hidden">
          <RegisterCta href={register} preview={preview} />
        </div>
      )}
    </main>
  );
}
