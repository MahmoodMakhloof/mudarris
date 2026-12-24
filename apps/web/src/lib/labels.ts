// Arabic labels for the API's enum values (public teacher page, register form, editor). Client-safe.

export type Grade =
  | '1st_primary' | '2nd_primary' | '3rd_primary' | '4th_primary' | '5th_primary' | '6th_primary'
  | '1st_preparatory' | '2nd_preparatory' | '3rd_preparatory'
  | '1st_secondary' | '2nd_secondary' | '3rd_secondary';
export type Honorific = 'mister' | 'ustaz' | 'miss' | 'ustaza';
export type Day = 'saturday' | 'sunday' | 'monday' | 'tuesday' | 'wednesday' | 'thursday' | 'friday';
export type Platform = 'website' | 'youtube' | 'facebook' | 'tiktok' | 'instagram' | 'telegram' | 'x' | 'whatsapp';

export const GRADE_LABELS: Readonly<Record<Grade, string>> = {
  '1st_primary': 'أولى ابتدائي',
  '2nd_primary': 'تانية ابتدائي',
  '3rd_primary': 'تالتة ابتدائي',
  '4th_primary': 'رابعة ابتدائي',
  '5th_primary': 'خامسة ابتدائي',
  '6th_primary': 'سادسة ابتدائي',
  '1st_preparatory': 'أولى إعدادي',
  '2nd_preparatory': 'تانية إعدادي',
  '3rd_preparatory': 'تالتة إعدادي',
  '1st_secondary': 'أولى ثانوي',
  '2nd_secondary': 'تانية ثانوي',
  '3rd_secondary': 'تالتة ثانوي',
};

export const HONORIFIC_LABELS: Readonly<Record<Honorific, string>> = {
  mister: 'مستر',
  ustaz: 'أستاذ',
  miss: 'مس',
  ustaza: 'أستاذة',
};

export const DAY_LABELS: Readonly<Record<Day, string>> = {
  saturday: 'السبت',
  sunday: 'الأحد',
  monday: 'الاتنين',
  tuesday: 'التلات',
  wednesday: 'الأربع',
  thursday: 'الخميس',
  friday: 'الجمعة',
};

export const PLATFORM_LABELS: Readonly<Record<Platform, string>> = {
  website: 'الموقع',
  youtube: 'يوتيوب',
  facebook: 'فيسبوك',
  tiktok: 'تيك توك',
  instagram: 'إنستجرام',
  telegram: 'تليجرام',
  x: 'إكس',
  whatsapp: 'واتساب',
};

const own = <T extends object>(o: T, k: string): k is Extract<keyof T, string> => Object.prototype.hasOwnProperty.call(o, k);

export const gradeLabel = (g: string): string | null => (own(GRADE_LABELS, g) ? GRADE_LABELS[g] : null);
export const dayLabel = (d: string): string | null => (own(DAY_LABELS, d) ? DAY_LABELS[d] : null);
export const platformLabel = (p: string): string | null => (own(PLATFORM_LABELS, p) ? PLATFORM_LABELS[p] : null);
export const honorificLabel = (h: string): string => (own(HONORIFIC_LABELS, h) ? HONORIFIC_LABELS[h] : '');

function clock12(totalMinutes: number): string {
  const m = ((totalMinutes % 1440) + 1440) % 1440;
  const h24 = Math.floor(m / 60);
  const min = m % 60;
  const h12 = h24 % 12 === 0 ? 12 : h24 % 12;
  // Western digits always (P0-DIGITS).
  return `${h12}:${String(min).padStart(2, '0')} ${h24 < 12 ? 'ص' : 'م'}`;
}

const minutesOf = (hhmm: string): number => {
  const [h, m] = hhmm.split(':').map(Number);
  return (h ?? 0) * 60 + (m ?? 0);
};

/** '16:00' -> '4:00 م', '09:30' -> '9:30 ص' (12-hour clock, Western digits per P0-DIGITS). */
export function formatTime12(hhmm: string): string {
  return clock12(minutesOf(hhmm));
}

export type Slot = { day: string; time: string; durationMinutes: number; location?: string };

/** `السبت والتلات`. */
const joinDays = (days: string[]): string => days.join(' و');

/** The classes of a week, the days that meet at one hour together: `السبت والتلات`, `4:00 م – 5:30 م`. */
export function slotLines(slots: Slot[]): { days: string; range: string }[] {
  const out = new Map<string, string[]>();
  for (const s of slots) {
    const { day, range } = formatSlot(s);
    const days = out.get(range) ?? [];
    if (day && !days.includes(day)) days.push(day);
    out.set(range, days);
  }
  return [...out].map(([range, days]) => ({ days: joinDays(days), range }));
}

/** A schedule slot as the day label and a «start – end» range; end = time + durationMinutes. */
export function formatSlot(s: Slot): { day: string; range: string } {
  const start = minutesOf(s.time);
  return { day: dayLabel(s.day) ?? '', range: `${clock12(start)} – ${clock12(start + s.durationMinutes)}` };
}
