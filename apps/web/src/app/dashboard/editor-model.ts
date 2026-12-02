// Pure model of the page editor: form state, validation and the diff against the loaded state.
import { deleteLink, profilePatch, setLink, type CommandInput } from '@/lib/commands';
import { canonicalEgyptPhone } from '@/lib/egypt';
import { GRADE_LABELS, PLATFORM_LABELS, type Grade, type Honorific, type Platform } from '@/lib/labels';
import type { Accent, PublicPage } from '@/lib/page-model';

export const ACCENTS: readonly Accent[] = ['champagne', 'sapphire', 'emerald', 'ruby', 'amethyst', 'teal', 'copper', 'graphite'];
export const GRADES = Object.keys(GRADE_LABELS) as Grade[];
export const PLATFORMS = Object.keys(PLATFORM_LABELS) as Platform[];
export const LIMITS = { displayName: 200, slogan: 200, bio: 2000, subjects: 30, subject: 60, url: 500 } as const;
export const GENDER_OF: Readonly<Record<Honorific, 'male' | 'female'>> = { mister: 'male', ustaz: 'male', miss: 'female', ustaza: 'female' };

/** `GET /profile` (the fields the editor uses). */
export type ProfileDto = {
  slug: string;
  displayName: string;
  honorific: Honorific;
  gender: 'male' | 'female';
  subjects: string[];
  gradesTaught: Grade[];
  contactPhone: string | null;
  slogan: string | null;
  bio: string | null;
  registrationOpen: boolean;
  accent: Accent;
  pageShowSchedule: boolean;
  logoVersion: string | null;
  coverVersion: string | null;
  links: { platform: Platform; url: string }[];
};

export type Form = {
  displayName: string;
  honorific: Honorific;
  subjects: string[];
  gradesTaught: Grade[];
  slogan: string;
  bio: string;
  contactPhone: string;
  accent: Accent;
  registrationOpen: boolean;
  pageShowSchedule: boolean;
  links: Record<Platform, string>;
};

export function formFromProfile(p: ProfileDto): Form {
  const links = Object.fromEntries(PLATFORMS.map((k) => [k, ''])) as Record<Platform, string>;
  for (const l of p.links) if (l.platform in links) links[l.platform] = l.url;
  return {
    displayName: p.displayName,
    honorific: p.honorific,
    subjects: [...p.subjects],
    gradesTaught: GRADES.filter((g) => p.gradesTaught.includes(g)),
    slogan: p.slogan ?? '',
    bio: p.bio ?? '',
    contactPhone: p.contactPhone ?? '',
    accent: p.accent,
    registrationOpen: p.registrationOpen,
    pageShowSchedule: p.pageShowSchedule,
    links,
  };
}

export const ERR = {
  name: 'اكتب اسمك',
  phone: 'رقم موبايل مصري مظبوط (01xxxxxxxxx)',
  url: 'اكتب رابط صح يبدأ بـ https://',
  whatsapp: 'رقم واتساب مصري مظبوط، أو رابط يبدأ بـ https://',
  tooLong: 'النص أطول من المسموح',
  server: 'القيمة دي مش مظبوطة',
} as const;

export type FieldKey = 'displayName' | 'contactPhone' | 'slogan' | 'bio' | 'subjects' | 'honorific' | 'gradesTaught' | `link:${Platform}`;
export type FieldErrors = Partial<Record<FieldKey | 'general', string>>;

const isHttps = (u: string): boolean => {
  if (!/^https:\/\//i.test(u) || u.length > LIMITS.url) return false;
  try {
    return new URL(u).hostname.length > 0;
  } catch {
    return false;
  }
};

/** A link input to the https URL to store: '' -> null (no link); a WhatsApp phone -> https://wa.me/20…; else error. */
export function normalizeLink(platform: Platform, raw: string): { url: string | null; error?: string } {
  const v = raw.trim();
  if (!v) return { url: null };
  if (platform === 'whatsapp' && !/^https:\/\//i.test(v)) {
    const c = canonicalEgyptPhone(v);
    return c ? { url: `https://wa.me/20${c.slice(1)}` } : { url: null, error: ERR.whatsapp };
  }
  return isHttps(v) ? { url: v } : { url: null, error: platform === 'whatsapp' ? ERR.whatsapp : ERR.url };
}

/** Empty -> null, else the trimmed text. */
const nullable = (s: string): string | null => (s.trim() === '' ? null : s.trim());
const sameList = (a: readonly string[], b: readonly string[]) => a.length === b.length && a.every((x, i) => x === b[i]);

export type Change = { cmd: CommandInput; platform?: Platform; commit: (base: Form) => Form };
export type Diff = { changes: Change[]; errors: FieldErrors };

/** Validates `cur` and lists what differs from `base` as commands: ONE profile.patch with only changed fields + links. */
export function diffForm(base: Form, cur: Form): Diff {
  const errors: FieldErrors = {};
  const fields: Record<string, unknown> = {};
  const fieldKeys: (keyof Form)[] = [];
  const put = (key: keyof Form, value: unknown) => {
    fields[key] = value;
    fieldKeys.push(key);
  };

  const name = cur.displayName.trim();
  if (!name) errors.displayName = ERR.name;
  else if (name.length > LIMITS.displayName) errors.displayName = ERR.tooLong;
  else if (name !== base.displayName) put('displayName', name);

  if (cur.honorific !== base.honorific) {
    fields.honorific = cur.honorific;
    fields.gender = GENDER_OF[cur.honorific]; // one select sets both: the API refuses a mismatch
    fieldKeys.push('honorific');
  }
  if (!sameList(cur.subjects, base.subjects)) put('subjects', cur.subjects);
  if (!sameList(cur.gradesTaught, base.gradesTaught)) put('gradesTaught', cur.gradesTaught);

  const slogan = nullable(cur.slogan);
  if ((slogan ?? '').length > LIMITS.slogan) errors.slogan = ERR.tooLong;
  else if ((slogan ?? '') !== base.slogan) put('slogan', slogan);
  const bio = nullable(cur.bio);
  if ((bio ?? '').length > LIMITS.bio) errors.bio = ERR.tooLong;
  else if ((bio ?? '') !== base.bio) put('bio', bio);

  let phoneCanonical = '';
  if (cur.contactPhone.trim()) {
    const c = canonicalEgyptPhone(cur.contactPhone);
    if (!c) errors.contactPhone = ERR.phone;
    else phoneCanonical = c;
  }
  if (!errors.contactPhone && phoneCanonical !== base.contactPhone) {
    fields.contactPhone = phoneCanonical || null;
    fieldKeys.push('contactPhone');
  }
  if (cur.accent !== base.accent) put('accent', cur.accent);
  if (cur.registrationOpen !== base.registrationOpen) put('registrationOpen', cur.registrationOpen);
  if (cur.pageShowSchedule !== base.pageShowSchedule) put('pageShowSchedule', cur.pageShowSchedule);

  const changes: Change[] = [];
  if (Object.keys(fields).length > 0) {
    changes.push({
      cmd: profilePatch(fields),
      commit: (b) => {
        const next: Form = { ...b };
        for (const k of fieldKeys) (next as Record<string, unknown>)[k] = k === 'contactPhone' ? phoneCanonical : k === 'displayName' ? name : k === 'slogan' ? (slogan ?? '') : k === 'bio' ? (bio ?? '') : cur[k];
        return next;
      },
    });
  }
  for (const p of PLATFORMS) {
    const n = normalizeLink(p, cur.links[p]);
    if (n.error) {
      errors[`link:${p}`] = n.error;
      continue;
    }
    const was = base.links[p].trim() || null;
    if (n.url === was) continue;
    const url = n.url;
    changes.push({
      platform: p,
      cmd: url === null ? deleteLink(p) : setLink(p, url),
      commit: (b) => ({ ...b, links: { ...b.links, [p]: url ?? '' } }),
    });
  }
  return { changes, errors };
}

/** `validation_failed` messages are `path: message` lines joined by `; ` (apps/api common/validate.ts); keep the last path segment. */
export function fieldsFromMessage(message: string): FieldErrors {
  const out: FieldErrors = {};
  for (const part of message.split(';')) {
    const path = part.trim().split(':')[0]?.trim() ?? '';
    const key = path.split('.').pop() as string;
    if (['displayName', 'contactPhone', 'slogan', 'bio', 'subjects', 'honorific', 'gradesTaught'].includes(key)) out[key as FieldKey] = ERR.server;
    else if (key === 'gender') out.honorific = ERR.server;
  }
  return out;
}

/** The page the preview shows: the form as the public page would render it (no schedule: the API's profile has none). */
export function previewPage(slug: string, f: Form, media: { logoUrl: string | null; coverUrl: string | null }): PublicPage {
  const phone = canonicalEgyptPhone(f.contactPhone);
  const links = PLATFORMS.flatMap((p) => {
    const n = normalizeLink(p, f.links[p]);
    return n.url ? [{ platform: p, url: n.url }] : [];
  });
  return {
    kind: 'page',
    slug,
    displayName: f.displayName.trim() || 'اسمك',
    honorific: f.honorific,
    gender: GENDER_OF[f.honorific],
    subjects: f.subjects,
    gradesTaught: f.gradesTaught,
    slogan: nullable(f.slogan),
    bio: nullable(f.bio),
    contactPhone: phone,
    accent: f.accent,
    logoUrl: media.logoUrl,
    coverUrl: media.coverUrl,
    links,
    registrationOpen: f.registrationOpen,
    schedule: [],
    updatedAt: new Date(0).toISOString(),
  };
}
