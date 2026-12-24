import type { Selectable } from 'kysely';
import { stripBidiControls } from '../common/text';
import type { TeacherLinksTable, TeacherProfilesTable } from '../db/schema';
import type { MediaKind } from '../settings/profile-media.service';
import type { PublicGroup } from './public-groups';

/** Same prefix as ProfileMediaService's public `v` (logoVersion/coverVersion). */
const VERSION_LEN = 16;

/**
 * Site-relative URL of a teacher's logo/cover (`/api` is the Caddy prefix of the API), or null when
 * none is set. `v` makes the response immutable-cacheable.
 */
export function publicMediaPath(slug: string, kind: MediaKind, sha256: string | null): string | null {
  return sha256 ? `/api/public/t/${slug}/media/${kind}?v=${sha256.slice(0, VERSION_LEN)}` : null;
}

export interface PublicPageView {
  kind: 'page';
  slug: string;
  displayName: string;
  honorific: Selectable<TeacherProfilesTable>['honorific'];
  gender: Selectable<TeacherProfilesTable>['gender'];
  subjects: string[];
  gradesTaught: string[];
  slogan: string | null;
  bio: string | null;
  contactPhone: string | null;
  accent: Selectable<TeacherProfilesTable>['accent'];
  logoUrl: string | null;
  coverUrl: string | null;
  links: { platform: string; url: string }[];
  registrationOpen: boolean;
  schedule: PublicGroup[];
  /** ISO timestamp: max(updated_at) of the profile, its links and its groups. */
  updatedAt: string;
}

export interface PublicMovedView {
  kind: 'moved';
  slug: string;
}

type ProfileRow = Selectable<TeacherProfilesTable>;
type LinkRow = Pick<Selectable<TeacherLinksTable>, 'platform' | 'url'>;

/**
 * The public teacher page. An allow-list: no prices, capacities, counts, billing or tenant status, and no id but a
 * group's own. `groups` are the active ones in display order; they are dropped when the teacher hides the schedule.
 * Every free-text value loses its direction overrides here (common/text.ts), whatever path stored it.
 */
export function publicPageView(
  slug: string,
  p: ProfileRow,
  tenantSuspended: boolean,
  links: LinkRow[],
  groups: PublicGroup[],
  updatedAt: Date,
): PublicPageView {
  return {
    kind: 'page',
    slug,
    displayName: stripBidiControls(p.display_name),
    honorific: p.honorific,
    gender: p.gender,
    subjects: p.subjects.map(stripBidiControls),
    gradesTaught: p.grades_taught,
    slogan: p.slogan === null ? null : stripBidiControls(p.slogan),
    bio: p.bio === null ? null : stripBidiControls(p.bio),
    contactPhone: p.contact_phone,
    accent: p.accent,
    logoUrl: publicMediaPath(slug, 'logo', p.logo_sha256),
    coverUrl: publicMediaPath(slug, 'cover', p.cover_sha256),
    links: links.map((l) => ({ platform: l.platform, url: l.url })),
    registrationOpen: p.registration_open && !tenantSuspended,
    schedule: p.page_show_schedule ? groups : [],
    updatedAt: updatedAt.toISOString(),
  };
}
