import { splitTeacherName } from './teacher-name';

describe('splitTeacherName', () => {
  it.each([
    ['أ. سامي عبد الله', 'سامي عبد الله', undefined],
    ['أ/ سامي', 'سامي', undefined],
    ['أ/سامي', 'سامي', undefined],
    ['ا. منى', 'منى', undefined],
    ['أستاذ سامي', 'سامي', 'ustaz'],
    ['الأستاذ سامي', 'سامي', 'ustaz'],
    ['استاذ/ سامي', 'سامي', 'ustaz'],
    ['أستاذة منى', 'منى', 'ustaza'],
    ['الاستاذه منى', 'منى', 'ustaza'],
    ['مستر أحمد', 'أحمد', 'mister'],
    ['مِستر أحمد', 'أحمد', 'mister'],
    ['ميس عبير', 'عبير', 'miss'],
    ['مس. عبير', 'عبير', 'miss'],
    ['Mr Ahmed', 'Ahmed', 'mister'],
    ['mr. ahmed', 'ahmed', 'mister'],
    ['Mister Ahmed', 'Ahmed', 'mister'],
    ['Miss Mona', 'Mona', 'miss'],
    ['Mrs. Mona', 'Mona', 'miss'],
    ['  مستر   أحمد  ', 'أحمد', 'mister'],
  ])('%s -> %s (%s)', (typed, name, honorific) => {
    expect(splitTeacherName(typed)).toEqual(honorific ? { name, honorific } : { name });
  });

  it.each([
    ['سامي عبد الله'],
    ['أحمد'], // starts with alef, but no dot or slash after it
    ['أ سامي'],
    ['مسعود علي'], // «مس» inside a name
    ['ميسرة حسن'],
    ['مستريح'],
    ['Mrinal Sen'],
    ['Msallam'],
    ['د. منى'], // a title with no honorific of its own: kept as typed
    ['م/ محمد'],
    ['Teacher'],
  ])('%s is left alone', (typed) => {
    expect(splitTeacherName(typed)).toEqual({ name: typed });
  });

  it('a name that is only a title is kept (never an empty name)', () => {
    expect(splitTeacherName('مستر')).toEqual({ name: 'مستر' });
    expect(splitTeacherName('أ.')).toEqual({ name: 'أ.' });
    expect(splitTeacherName('Mr.')).toEqual({ name: 'Mr.' });
  });

  it('peels one title only', () => {
    expect(splitTeacherName('مستر أ. سامي')).toEqual({ name: 'أ. سامي', honorific: 'mister' });
  });
});
