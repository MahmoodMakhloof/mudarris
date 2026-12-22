import { stripBidiControls } from './text';

describe('stripBidiControls', () => {
  it('removes overrides, embeddings and isolates wherever they are', () => {
    // U+202E makes "gnp.exe" read as "exe.png" on screen
    expect(stripBidiControls('photo\u202Egnp.exe')).toBe('photognp.exe');
    for (const c of ['\u202A', '\u202B', '\u202C', '\u202D', '\u202E', '\u2066', '\u2067', '\u2068', '\u2069']) {
      expect(stripBidiControls(`${c}أحمد${c} حسن${c}`)).toBe('أحمد حسن');
    }
  });

  it('keeps what Arabic and mixed text need', () => {
    const marks = 'سعر\u200F 50 EGP\u200E، می\u200Cخواهم، ؜';
    expect(stripBidiControls(marks)).toBe(marks);
    expect(stripBidiControls('👨\u200D👩\u200D👧')).toBe('👨\u200D👩\u200D👧');
    expect(stripBidiControls('')).toBe('');
  });
});
