import type { Selectable } from 'kysely';
import { stripBidiControls } from '../common/text';
import type { GroupsTable, TeacherLinksTable, TeacherProfilesTable } from '../db/schema';
import type { MediaKind } from '../settings/profile-media.service';

/** Same prefix as ProfileMediaService's public `v` (logoVersion/coverVersion). */
const VERSION_LEN = 16;

/**
 * Site-relative URL of a teacher's logo/cover (`/api` is the Caddy prefix of the API), or null when
 * none is set. `v` makes the response immutable-cacheable.
 */
export function publicMediaPath(slug: string, kind: MediaKind, sha256: string | null): string | null {
  return sha256 ? `/api/public/t/${slug}/media/${kind}?v=${sha256.slice(0, VERSION_LEN)}` : null;
}

/** One stored group schedule item (group.commands `scheduleItem`). */
export interface PublicSlot {
  day: string;
  time: string;
  durationMinutes: number;
  location?: string;
}

export interface PublicScheduleGroup {
  name: string;
  subject: string;
  gradeYear: string;
  isOnline: boolean;
  slots: PublicSlot[];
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
  schedule: PublicScheduleGroup[];
  /** ISO timestamp: max(updated_at) of the profile, its links and its groups. */
  updatedAt: string;
}

export interface PublicMovedView {
  kind: 'moved';
  slug: string;
}

type ProfileRow = Selectable<TeacherProfilesTable>;
type LinkRow = Pick<Selectable<TeacherLinksTable>, 'platform' | 'url'>;
type GroupRow = Pick<Selectable<GroupsTable>, 'name' | 'subject' | 'grade_year' | 'is_online' | 'schedule'>;

const DAYS = new Set(['saturday', 'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday']);
const TIME_RE = /^([01]\d|2[0-3]):[0-5]\d$/;

/**
 * Copies only the known slot keys, so nothing stored beside them can reach the public page. An item
 * without a valid day, HH:MM time and positive whole duration is dropped (null) rather than rendered as "undefined".
 */
function slot(raw: unknown): PublicSlot | null {
  if (!raw || typeof raw !== 'object') return null;
  const s = raw as Record<string, unknown>;
  if (typeof s.day !== 'string' || !DAYS.has(s.day) || typeof s.time !== 'string' || !TIME_RE.test(s.time)) return null;
  if (typeof s.durationMinutes !== 'number' || !Number.isInteger(s.durationMinutes) || s.durationMinutes <= 0) return null;
  return {
    day: s.day,
    time: s.time,
    durationMinutes: s.durationMinutes,
    ...(typeof s.location === 'string' ? { location: stripBidiControls(s.location) } : {}),
  };
}

/**
 * The public teacher page. An allow-list: no prices, capacities, counts, ids, billing or tenant status.
 * `groups` are the active ones in display order; they are dropped when the teacher hides the schedule.
 * Every free-text value loses its direction overrides here (common/text.ts), whatever path stored it.
 */
export function publicPageView(
  slug: string,
  p: ProfileRow,
  tenantSuspended: boolean,
  links: LinkRow[],
  groups: GroupRow[],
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
    schedule: p.page_show_schedule
      ? groups.map((g) => ({
          name: stripBidiControls(g.name),
          subject: stripBidiControls(g.subject),
          gradeYear: g.grade_year,
          isOnline: g.is_online,
          slots: (Array.isArray(g.schedule) ? g.schedule : []).map(slot).filter((x): x is PublicSlot => x !== null),
        }))
      : [],
    updatedAt: updatedAt.toISOString(),
  };
}
