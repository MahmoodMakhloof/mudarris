export const HONORIFICS = ['mister', 'ustaz', 'miss', 'ustaza'] as const;
export type Honorific = (typeof HONORIFICS)[number];

export const GENDER_OF_HONORIFIC: Readonly<Record<Honorific, 'male' | 'female'>> = {
  mister: 'male',
  ustaz: 'male',
  miss: 'female',
  ustaza: 'female',
};

/** What may follow a title: a separator or the end of the string (so «مسعود» is never read as «مس» + «عود»). */
const END = String.raw`(?=[\s./:\-ـ]|$)`;

/**
 * Leading titles as teachers type them, most specific first. `honorific` is null for the bare abbreviation
 * («أ.», «أ/»), which is written the same by men and women: it is dropped without deciding the honorific.
 */
const TITLES: readonly { re: RegExp; honorific: Honorific | null }[] = [
  { re: new RegExp(String.raw`^(?:ال)?[أاإآ]ستاذ[ةه]${END}`), honorific: 'ustaza' },
  { re: new RegExp(String.raw`^(?:ال)?[أاإآ]ستاذ${END}`), honorific: 'ustaz' },
  { re: new RegExp(String.raw`^(?:ال)?مِ?ستر${END}`), honorific: 'mister' },
  { re: new RegExp(String.raw`^(?:ال)?م(?:ي|ِ)?س${END}`), honorific: 'miss' },
  { re: new RegExp(String.raw`^(?:mister|mr)${END}`, 'i'), honorific: 'mister' },
  { re: new RegExp(String.raw`^(?:miss|mrs|ms)${END}`, 'i'), honorific: 'miss' },
  { re: /^[أا]\s*[./]/, honorific: null },
];

/**
 * Splits a typed teacher name into the name and the title it started with.
 *
 * The honorific is its own profile field and every surface (teacher page, notifications, cards, the family app)
 * prints `<honorific> <displayName>`. People habitually type the title into the name box («أ. سامي عبد الله»,
 * «مستر أحمد», "Mr Ahmed"), which then reads «أستاذ أ. سامي عبد الله». This peels one leading title off.
 *
 * - A recognised word decides the honorific (`مستر` -> mister, `أستاذة` -> ustaza, `Miss` -> miss ...).
 * - The bare abbreviation (`أ.`, `أ/`) is only removed: `honorific` stays undefined.
 * - A name that is nothing but a title is left alone, and so is any title this does not know (`د.`, `م/`).
 */
export function splitTeacherName(raw: string): { name: string; honorific?: Honorific } {
  const typed = raw.trim();
  for (const t of TITLES) {
    const m = t.re.exec(typed);
    if (!m) continue;
    const name = typed.slice(m[0].length).replace(/^[\s./:\-ـ]+/, '').trim();
    if (!name) return { name: typed };
    return t.honorific ? { name, honorific: t.honorific } : { name };
  }
  return { name: typed };
}
