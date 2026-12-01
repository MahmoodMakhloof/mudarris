export interface FamilyScheduleItem {
  day: string;
  time: string;
  durationMinutes: number;
  location?: string;
}

export interface FamilyStudentView {
  id: string;
  name: string;
  status: 'active' | 'inactive' | 'suspended';
  joinDate: string | null;
  group: {
    id: string;
    name: string;
    subject: string;
    stage: string;
    gradeYear: string;
    isOnline: boolean;
    schedule: FamilyScheduleItem[];
  } | null;
  privateSchedule: FamilyScheduleItem[] | null;
}

interface StudentRow {
  id: string;
  name: string;
  status: 'active' | 'inactive' | 'suspended';
  join_date: string | null;
  is_private: boolean;
  private_schedule: unknown;
}
interface GroupRow {
  id: string;
  name: string;
  subject: string;
  stage: string;
  grade_year: string;
  is_online: boolean;
  schedule: unknown;
  status: 'active' | 'archived' | 'deleted';
}

/** Whitelists schedule item keys (a schedule jsonb is never passed through as-is). */
export function scheduleItems(raw: unknown): FamilyScheduleItem[] {
  if (!Array.isArray(raw)) return [];
  return raw.map((i: FamilyScheduleItem) => ({
    day: i.day,
    time: i.time,
    durationMinutes: i.durationMinutes,
    ...(i.location ? { location: i.location } : {}),
  }));
}

/** Same for both scopes. Omits phones, parent, discount/fee fields, family id, card code, notes, group colour/price/capacity. */
export function familyStudentView(s: StudentRow, g: GroupRow | null): FamilyStudentView {
  return {
    id: s.id,
    name: s.name,
    status: s.status,
    joinDate: s.join_date,
    group:
      g && g.status !== 'deleted'
        ? { id: g.id, name: g.name, subject: g.subject, stage: g.stage, gradeYear: g.grade_year, isOnline: g.is_online, schedule: scheduleItems(g.schedule) }
        : null,
    privateSchedule: s.is_private ? scheduleItems(s.private_schedule) : null,
  };
}
