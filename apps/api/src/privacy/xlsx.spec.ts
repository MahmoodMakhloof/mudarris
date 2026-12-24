import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { workbook } from './xlsx';

/** Read back by a program that knows the format and shares no code with the writer. */
const READER = `
import json, sys, zipfile, xml.etree.ElementTree as ET
z = zipfile.ZipFile(sys.argv[1])
assert z.testzip() is None
ns = {'m': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
names = [s.get('name') for s in ET.fromstring(z.read('xl/workbook.xml')).find('m:sheets', ns)]
out = {}
for i, name in enumerate(names):
    sheet = ET.fromstring(z.read(f'xl/worksheets/sheet{i + 1}.xml'))
    assert sheet.find('m:sheetViews/m:sheetView', ns).get('rightToLeft') == '1'
    rows = []
    for r in sheet.find('m:sheetData', ns):
        rows.append([
            c.find('m:is/m:t', ns).text if c.get('t') == 'inlineStr' else (float(c.find('m:v', ns).text) if c.find('m:v', ns) is not None else None)
            for c in r])
    out[name] = rows
print(json.dumps(out))
`;

describe('workbook', () => {
  it('gives a file another program reads: Arabic, numbers, empty cells, and text that looks like a formula or like XML', () => {
    const dir = mkdtempSync(join(tmpdir(), 'xlsx-'));
    try {
      const file = join(dir, 'a.xlsx');
      writeFileSync(
        file,
        workbook([
          {
            name: 'الطلاب',
            columns: [{ title: 'الاسم', width: 24 }, { title: 'المبلغ', width: 10 }],
            rows: [['عمر & طارق <ثانوي>', 250.5], ['=1+1', null], [' "اقتباس"\u0007\ud800', 0]],
          },
          { name: 'فاضي', columns: [{ title: 'عمود', width: 10 }], rows: [] },
        ]),
      );
      const read = JSON.parse(execFileSync('python3', ['-I', '-c', READER, file], { encoding: 'utf8' }));
      expect(read).toEqual({
        الطلاب: [['الاسم', 'المبلغ'], ['عمر & طارق <ثانوي>', 250.5], ['=1+1', null], [' "اقتباس"', 0]],
        فاضي: [['عمود']],
      });
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
