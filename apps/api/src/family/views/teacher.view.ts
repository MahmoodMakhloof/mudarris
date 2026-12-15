import type { Selectable } from 'kysely';
import type { TeacherLinksTable, TeacherProfilesTable } from '../../db/schema';
import { publicMediaPath } from '../../public/public-page.view';
import { ACCENT_HEX } from '../../settings/accents';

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
  /** logoUrl: absolute URL of the public logo (null without a logo or a slug); accentColor: `#RRGGBB` of the page accent. */
  branding: { logoUrl: string | null; accentColor: string };
  timezone: string;
}

/** Public-facing teacher branding. Deliberately omits billing, registration, currency and tenant status. */
export function familyTeacherView(p: TeacherProfileRow, slug: string | null, links: LinkRow[], appWebUrl: string): FamilyTeacherView {
  const logoPath = slug ? publicMediaPath(slug, 'logo', p.logo_sha256) : null;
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
    branding: { logoUrl: logoPath ? `${appWebUrl}${logoPath}` : null, accentColor: ACCENT_HEX[p.accent] },
    timezone: p.timezone,
  };
}
