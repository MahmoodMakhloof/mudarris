import type { Selectable } from 'kysely';
import type { TeacherLinksTable, TeacherProfilesTable } from '../../db/schema';

type TeacherProfileRow = Selectable<TeacherProfilesTable>;
type LinkRow = Pick<Selectable<TeacherLinksTable>, 'platform' | 'url'>;

export interface FamilyTeacherView {
  tenantId: string;
  slug: string | null;
  displayName: string;
  honorific: 'mister' | 'ustaz' | 'miss' | 'ustaza';
  gender: 'male' | 'female';
  subjects: string[];
  gradesTaught: string[];
  slogan: string | null;
  bio: string | null;
  contactPhone: string | null;
  links: { platform: string; url: string }[];
  /** Placeholder until Phase 5 adds the columns; keys are fixed now. */
  branding: { logoUrl: null; accentColor: null };
  timezone: string;
}

/** Public-facing teacher branding. Deliberately omits billing, registration, currency and tenant status. */
export function familyTeacherView(p: TeacherProfileRow, slug: string | null, links: LinkRow[]): FamilyTeacherView {
  return {
    tenantId: p.tenant_id,
    slug,
    displayName: p.display_name,
    honorific: p.honorific,
    gender: p.gender,
    subjects: p.subjects,
    gradesTaught: p.grades_taught,
    slogan: p.slogan,
    bio: p.bio,
    contactPhone: p.contact_phone,
    links: links.map((l) => ({ platform: l.platform, url: l.url })),
    branding: { logoUrl: null, accentColor: null },
    timezone: p.timezone,
  };
}
