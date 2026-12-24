import Link from 'next/link';
import type { ReactNode } from 'react';
import { Icon as Glyph, type IconName } from '@/components/marketing/Icons';
import { Button } from '@/components/ui/Button';
import { Logo } from '@/components/ui/Logo';
import { Pill } from '@/components/ui/Pill';
import { GRADE_LABELS, gradeLabel, platformLabel, slotLines, type Honorific } from '@/lib/labels';
import { groupPlace, safeHttpUrl, teacherName, teacherNoun, willContact, type PublicPage, type PublicScheduleGroup } from '@/lib/page-model';

// The public teacher page. Server-rendered; the only client island is
// the register Button (a native <a>, P5-CSP-NAV).
// A solid band of the teacher's accent on top (.md-tp-top re-points the tokens at it, like the marketing bands); below it the
// accent is a fill only (P0-ACCENT): tiles, the CTA and tints, never text or a border.
// It lays itself out by its own width (container queries), because the editor shows it in a column.
// `preview` (the editor, Task 14) renders every link inert.

const ABOUT: Record<Honorific, string> = { mister: 'عن المستر', ustaz: 'عن الأستاذ', miss: 'عن المس', ustaza: 'عن الأستاذة' };

/** What every student's family sees in the family app, whoever the teacher is. */
const FOLLOW: { icon: IconName; title: string; body: string }[] = [
  { icon: 'checks', title: 'الحضور', body: 'إشعار في وقتها: حضر ولا غاب.' },
  { icon: 'book', title: 'الواجب', body: 'الواجب بالنص، وميعاد الحصة الجاية.' },
  { icon: 'trophy', title: 'الدرجات', body: 'نتيجة كل امتحان والمستوى ماشي إزاي.' },
  { icon: 'cash', title: 'الحساب', body: 'المدفوع والباقي بالتفصيل.' },
];

/** wa.me wants the international number without +: 01012345678 -> 201012345678. */
export function waNumber(phone: string): string | null {
  const d = phone.replace(/\D/g, '');
  if (/^01\d{9}$/.test(d)) return '20' + d.slice(1);
  if (/^201\d{9}$/.test(d)) return d;
  return null;
}

/** «سجّل دلوقتي»: a native link (document navigation, P5-CSP-NAV); inert in preview. */
function RegisterCta({ href, preview, kind }: { href: string; preview?: boolean; kind: 'primary' | 'accent' }) {
  const look = `md-tp-btn ${kind === 'accent' ? 'md-tp-btn--accent' : 'md-tp-btn--main'}`;
  if (preview) return <span className={look}>سجّل دلوقتي</span>;
  return (
    <Button native href={href} kind={kind} className="md-tp-btn">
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

/** One group: when it meets and where. While registration is open, a tap opens the form with this group chosen. */
function Group({ group: g, register, preview }: { group: PublicScheduleGroup; register: string | null; preview?: boolean }) {
  const place = groupPlace(g);
  const open = register !== null && !g.full;
  return (
    <li className="md-tp-group" data-full={g.full || undefined}>
      <span className="md-tp-tile">
        <Glyph name={g.isOnline ? 'phone' : 'week'} size={24} />
      </span>
      <div className="md-tp-group__text">
        <p className="md-tp-group__name">
          {g.name}
          {g.full && <Pill>مكتملة</Pill>}
        </p>
        {slotLines(g.slots).map((l) => (
          <p key={l.range} className="md-tp-group__when">
            <b>{l.days}</b>
            <span>{l.range}</span>
          </p>
        ))}
        {place && <p className="md-tp-group__place">{place}</p>}
      </div>
      {open && (
        <A href={`${register}?group=${g.id}`} preview={preview} className="md-tp-group__go">
          سجّل في المجموعة دي
        </A>
      )}
    </li>
  );
}

function Schedule({ groups, register, preview }: { groups: PublicScheduleGroup[]; register: string | null; preview?: boolean }) {
  const order = Object.keys(GRADE_LABELS);
  const grades = [...new Set(groups.map((g) => g.gradeYear))].sort((a, b) => order.indexOf(a) - order.indexOf(b));
  return (
    <section className="md-tp-part" aria-labelledby="tp-sched">
      <div className="md-tp-wrap">
        <h2 className="md-tp-h" id="tp-sched">مواعيد المجموعات</h2>
        {/* A column for each grade; the groups of a single grade spread over the width. */}
        <div className="md-tp-sched" data-grades={grades.length > 1 || undefined}>
          {grades.map((grade) => (
            <div key={grade}>
              {grades.length > 1 && <h3 className="md-tp-grade">{gradeLabel(grade) ?? 'مجموعات تانية'}</h3>}
              <ul className="md-tp-groups">
                {groups
                  .filter((g) => g.gradeYear === grade)
                  .map((g) => (
                    <Group key={g.id} group={g} register={register} preview={preview} />
                  ))}
              </ul>
            </div>
          ))}
        </div>
      </div>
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
  const direct = links.filter((c) => c.key === 'wa' || c.key === 'tel');
  const groups = page.schedule.filter((g) => g.slots.length > 0);
  const register = page.registrationOpen ? `/${page.slug}/register` : null;
  const monogram = Array.from(page.displayName.trim())[0] ?? '';

  return (
    <main data-accent={page.accent} className="md-tp bg-bg text-text">
      <header className="md-tp-top">
        {/* eslint-disable-next-line @next/next/no-img-element -- same-origin API media, already versioned and sized */}
        {page.coverUrl && <img src={page.coverUrl} alt="" className="md-tp-cover" />}
        <div className="md-tp-wrap md-tp-hero">
          {page.logoUrl ? (
            // eslint-disable-next-line @next/next/no-img-element -- same-origin API media
            <img src={page.logoUrl} alt={`لوجو ${name}`} width={132} height={132} className="md-tp-logo" />
          ) : (
            <span className="md-tp-logo md-tp-logo--mono" data-monogram aria-hidden="true">
              {monogram}
            </span>
          )}
          <div className="md-tp-who">
            {page.subjects[0] && (
              <p className="md-tp-role">
                {teacherNoun(page.gender)} {page.subjects.join(' و')}
              </p>
            )}
            <h1>{name}</h1>
            {page.slogan && <p className="md-tp-slogan">{page.slogan}</p>}
            {grades.length > 0 && (
              <ul className="md-tp-grades">
                {grades.map((g, i) => (
                  <li key={`${i}-${g}`}>{g}</li>
                ))}
              </ul>
            )}
            {(register || direct.length > 0) && (
              <div className="md-tp-cta">
                {register && (
                  // On a phone it stays at the bottom of the screen instead (.md-tp-sticky).
                  <div className="md-tp-cta__wide">
                    <RegisterCta href={register} preview={preview} kind="primary" />
                  </div>
                )}
                {direct.map((c) => (
                  <A key={c.key} href={c.href} preview={preview} external={c.external} className="md-tp-btn md-tp-btn--ghost">
                    {c.icon}
                    {c.label}
                  </A>
                ))}
              </div>
            )}
            {register && <p className="md-tp-note">املا الاستمارة و{willContact(page.gender)} المجموعة والميعاد.</p>}
          </div>
        </div>
      </header>

      {groups.length > 0 && <Schedule groups={groups} register={register} preview={preview} />}

      {page.bio && (
        <section className="md-tp-part md-tp-part--sheet" aria-labelledby="tp-about">
          <div className="md-tp-wrap">
            <h2 className="md-tp-h" id="tp-about">{ABOUT[page.honorific] ?? 'نبذة'}</h2>
            <p className="md-tp-bio">{page.bio}</p>
          </div>
        </section>
      )}

      <section className="md-tp-part md-tp-part--tint" aria-labelledby="tp-follow">
        <div className="md-tp-wrap md-tp-app">
          <div>
            <h2 className="md-tp-h" id="tp-follow">تابع ابنك من موبايلك</h2>
            <p className="md-tp-lead">كل طالب ليه كود، ولي أمره بيفتح بيه تطبيق العائلة ويشوف كل حاجة أول بأول. التطبيق مجاني.</p>
            <ul className="md-tp-follow">
              {FOLLOW.map((f) => (
                <li key={f.title}>
                  <span className="md-tp-tile">
                    <Glyph name={f.icon} size={24} />
                  </span>
                  <div>
                    <h3>{f.title}</h3>
                    <p>{f.body}</p>
                  </div>
                </li>
              ))}
            </ul>
          </div>
          {/* The app takes the teacher's colour, so its picture does too (test/screens/site_shots_test.dart in the family app). */}
          <div className="md-tp-phone">
            {/* eslint-disable-next-line @next/next/no-img-element -- already sized and compressed */}
            <img src={`/app/family/${page.accent}.webp`} alt="تطبيق العائلة: آخر امتحان، والحصة الجاية، والواجب" width={600} height={900} loading="lazy" decoding="async" />
          </div>
        </div>
      </section>

      {links.length > 0 && (
        <section className="md-tp-part md-tp-part--sheet" aria-labelledby="tp-contact">
          <div className="md-tp-wrap">
            <h2 className="md-tp-h" id="tp-contact">تواصل معانا</h2>
            <div className="md-tp-contacts">
              {links.map((c) => (
                <A key={c.key} href={c.href} preview={preview} external={c.external} className="md-tp-contact">
                  <span className="md-tp-tile">{c.icon}</span>
                  {c.label}
                </A>
              ))}
            </div>
          </div>
        </section>
      )}

      <footer className="md-tp-foot">
        <span>صفحة على مدرِس</span>
        {preview ? (
          <Logo size={26} />
        ) : (
          <Link href="/" aria-label="مدرِس" className="inline-flex">
            <Logo size={26} />
          </Link>
        )}
        <A href="/signup" preview={preview} className="md-tp-foot__own">
          انت مدرس؟ اعمل صفحتك مجاناً
        </A>
      </footer>

      {register && (
        <div className="md-tp-sticky">
          <RegisterCta href={register} preview={preview} kind="accent" />
        </div>
      )}
    </main>
  );
}
