// Client-safe model of the public teacher page: types and pure helpers. `public-page.ts` (server-only loader)
// re-exports these; TeacherPageView and the dashboard editor preview import from here so no server-only code
// reaches a client bundle.
import { HONORIFIC_LABELS, type Honorific } from './labels';

export type Accent = 'champagne' | 'sapphire' | 'emerald' | 'ruby' | 'amethyst' | 'teal' | 'copper' | 'graphite';
export type PublicSlot = { day: string; time: string; durationMinutes: number; location?: string };
export type PublicScheduleGroup = { name: string; subject: string; gradeYear: string; isOnline: boolean; slots: PublicSlot[] };

/**
 * «هيتواصل معاك يأكد» for a man, «هتتواصل معاك تأكد» for a woman: the page talks about the teacher in the third
 * person, and Arabic verbs carry the gender.
 */
export const willContact = (gender: 'male' | 'female'): string => (gender === 'female' ? 'هتتواصل معاك تأكد' : 'هيتواصل معاك يأكد');

/** «مدرس» or «مدرسة», as in «مدرسة فيزياء». */
export const teacherNoun = (gender: 'male' | 'female'): string => (gender === 'female' ? 'مدرسة' : 'مدرس');

/** The `GET /public/t/:slug` page payload (API Task 3, public-page.view.ts). */
export type PublicPage = {
  kind: 'page';
  slug: string;
  displayName: string;
  honorific: Honorific;
  gender: 'male' | 'female';
  subjects: string[];
  gradesTaught: string[];
  slogan: string | null;
  bio: string | null;
  contactPhone: string | null;
  accent: Accent;
  /** Site-relative (`/api/public/t/<slug>/media/logo?v=…`) or null. */
  logoUrl: string | null;
  coverUrl: string | null;
  links: { platform: string; url: string }[];
  registrationOpen: boolean;
  schedule: PublicScheduleGroup[];
  updatedAt: string;
};
export type PublicMoved = { kind: 'moved'; slug: string };
export type PublicResult = PublicPage | PublicMoved;

export const teacherName = (p: Pick<PublicPage, 'honorific' | 'displayName'>): string =>
  [HONORIFIC_LABELS[p.honorific], p.displayName].filter(Boolean).join(' ');

/** Only absolute http(s) URLs are ever rendered as teacher links (the API already enforces https). */
export function safeHttpUrl(u: string): string | null {
  try {
    const url = new URL(u);
    return url.protocol === 'https:' || url.protocol === 'http:' ? url.href : null;
  } catch {
    return null;
  }
}

