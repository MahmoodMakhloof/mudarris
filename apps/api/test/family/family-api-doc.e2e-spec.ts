import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { PATH_METADATA, METHOD_METADATA } from '@nestjs/common/constants';
import { INestApplication, RequestMethod } from '@nestjs/common';
import { CLOCK } from '../../src/common/clock';
import {
  FAMILY_EXAMS_SOURCE,
  type FamilyExamResultSummary,
  type FamilyExamsSource,
} from '../../src/family/exams.source';
import { FamilyController } from '../../src/family/family.controller';
import { AMOUNT_KEYS } from '../../src/family/views/money.student';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys, familyGet, familyToken } from '../support/family';
import { seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const DOC = join(__dirname, '../../../../docs/FAMILY_API.md');
const OPTIONAL = '<optional>';
const EXAM_ID = '11111111-1111-4111-8111-111111111111';

const exam: FamilyExamResultSummary = {
  examId: EXAM_ID,
  title: 'Algebra quiz',
  subject: 'math',
  examDate: '2026-12-01',
  status: 'graded',
  score: '17.00',
  totalMarks: '20.00',
  percent: 85,
  submittedAt: '2026-12-01T10:30:00.000Z',
};
const examsSource: FamilyExamsSource = {
  list: () => Promise.resolve([exam]),
  detail: (_t, _f, id) =>
    Promise.resolve(
      id === EXAM_ID
        ? {
            ...exam,
            answers: [
              {
                questionId: '22222222-2222-4222-8222-222222222222',
                kind: 'mcq',
                correct: true,
                marks: '2.00',
                maxMarks: '2.00',
              },
            ],
            gradedPaperUrls: [],
          }
        : null,
    ),
  latest: () => Promise.resolve(exam),
};

/** `a.b`, `a[]`, `a[].b`: every key path of a JSON value; an array adds `path[]` and the union of its elements. */
function keyPaths(v: unknown, prefix = '', out = new Set<string>()): Set<string> {
  if (Array.isArray(v)) {
    out.add(`${prefix}[]`);
    for (const e of v) keyPaths(e, `${prefix}[]`, out);
  } else if (v && typeof v === 'object') {
    for (const [k, x] of Object.entries(v)) {
      const p = prefix ? `${prefix}.${k}` : k;
      out.add(p);
      keyPaths(x, p, out);
    }
  }
  return out;
}

/** Paths whose documented value is the string "<optional>" (allowed to be missing live). */
function optionalPaths(v: unknown, prefix = '', out = new Set<string>()): Set<string> {
  if (Array.isArray(v)) for (const e of v) optionalPaths(e, `${prefix}[]`, out);
  else if (v && typeof v === 'object')
    for (const [k, x] of Object.entries(v)) {
      const p = prefix ? `${prefix}.${k}` : k;
      if (x === OPTIONAL) out.add(p);
      optionalPaths(x, p, out);
    }
  return out;
}

interface Section {
  heading: string;
  scope: string;
  blocks: Record<'parent' | 'student', unknown | undefined>;
}

function parseDoc(text: string): Section[] {
  return text
    .split(/^(?=## )/m)
    .filter((s) => /^## (GET|POST) \/family\//.test(s))
    .map((s) => {
      const blocks: Section['blocks'] = { parent: undefined, student: undefined };
      for (const m of s.matchAll(/Response \((parent|student)\):\s*\n```json\n([\s\S]*?)\n```/g))
        blocks[m[1] as 'parent' | 'student'] = JSON.parse(m[2]);
      return {
        heading: s.split('\n')[0].slice(3).trim(),
        scope: /^Scope: (parent|student|both)\s*$/m.exec(s)?.[1] ?? '',
        blocks,
      };
    });
}

describe('docs/FAMILY_API.md matches the live family responses', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let doc: string;
  const nowMs = Date.parse('2026-12-10T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, {
      overrides: [
        { token: CLOCK, value: () => nowMs },
        { token: FAMILY_EXAMS_SOURCE, value: examsSource },
      ],
    }));
    doc = readFileSync(DOC, 'utf8');
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);

  const one = async (token: string, c: ReturnType<typeof cmd>) => {
    expect((await postCommands(app, token, [c])).body.results[0]).toMatchObject({ status: 'applied' });
  };

  /** One rich student: group with schedules, links, invoices, a refund, credit, all attendance and homework statuses. */
  async function fixture() {
    const t = await signupTeacher(app, 'doc@mail.com');
    const A = await seedBillableStudent(app, t.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    await tdb.owner.query(`update groups set schedule = $1::jsonb where id = $2`, [
      JSON.stringify([
        { day: 'saturday', time: '16:00', durationMinutes: 90, location: 'Hall A' },
        { day: 'monday', time: '16:00', durationMinutes: 90 },
      ]),
      A.groupId,
    ]);
    await one(t.accessToken, cmd('profile.patch', { fields: { graceDays: 5 } }));
    await one(t.accessToken, cmd('teacher_link.set', { platform: 'whatsapp', url: 'https://wa.me/201000000000' }));
    for (const m of ['2026-11', '2026-12'])
      await one(t.accessToken, cmd('invoice.create', { studentId: A.studentId, month: m }));
    await one(
      t.accessToken,
      cmd('payment.record', { studentId: A.studentId, month: '2026-11', amount: '370.00', method: 'cash' }),
    );
    await one(t.accessToken, cmd('credit.refund', { studentId: A.studentId, amount: '20.00', note: 'x' }));
    await one(
      t.accessToken,
      cmd('payment.record', { studentId: A.studentId, month: '2026-12', amount: '100.00', method: 'instapay' }),
    );
    const rows: [string, string, string][] = [
      ['attendance', '2026-12-02', 'present'],
      ['attendance', '2026-12-03', 'absent'],
      ['attendance', '2026-12-04', 'late'],
      ['homework', '2026-12-02', 'done'],
      ['homework', '2026-12-03', 'not_done'],
      ['homework', '2026-12-04', 'late'],
      ['homework', '2026-12-05', 'not_submitted'],
    ];
    for (const [table, date, status] of rows) {
      await tdb.owner.query(
        `insert into ${table} (id, tenant_id, student_id, group_id, date, status, marked_by, notes) values ($1,$2,$3,$4,$5,$6,$7,'Good work')`,
        [randomUUID(), t.tenantId, A.studentId, A.groupId, date, status, t.userId],
      );
    }
    return {
      parent: await familyToken(app, t.accessToken, A.studentId, 'parent'),
      student: await familyToken(app, t.accessToken, A.studentId, 'student'),
    };
  }

  const livePath = (heading: string) => heading.replace(/^GET /, '').replace(':examId', EXAM_ID);

  it('headings equal the reflected controller GET routes plus POST /family/redeem', () => {
    const proto = FamilyController.prototype as unknown as Record<string, unknown>;
    const gets = Object.getOwnPropertyNames(proto)
      .filter(
        (n) => n !== 'constructor' && Reflect.getMetadata(METHOD_METADATA, proto[n] as object) === RequestMethod.GET,
      )
      .map((n) => `GET /family/${Reflect.getMetadata(PATH_METADATA, proto[n] as object)}`);
    const documented = parseDoc(doc).map((s) => s.heading);
    expect([...documented].sort()).toEqual([...gets, 'POST /family/redeem'].sort());
  });

  it('every documented route declares a scope line', () => {
    for (const s of parseDoc(doc)) expect(`${s.heading} -> ${s.scope}`).toMatch(/-> (parent|student|both)$/);
  });

  it('no documented student response contains an amount key', () => {
    for (const s of parseDoc(doc)) {
      if (s.blocks.student === undefined) continue;
      expect(deepKeys(s.blocks.student).filter((k) => (AMOUNT_KEYS as readonly string[]).includes(k))).toEqual([]);
    }
  });

  it('live key paths equal the documented example key paths for every route and scope', async () => {
    const f = await fixture();
    for (const s of parseDoc(doc).filter((x) => x.heading.startsWith('GET '))) {
      const path = livePath(s.heading);
      for (const scope of ['parent', 'student'] as const) {
        const live = await familyGet(app, f[scope], path);
        if (s.scope === 'parent' && scope === 'student') {
          expect(`${s.heading} ${live.status} ${live.body.error?.code}`).toBe(`${s.heading} 403 forbidden_scope`);
          continue;
        }
        expect(`${s.heading} ${scope} ${live.status}`).toBe(`${s.heading} ${scope} 200`);
        const example = s.blocks[scope] ?? s.blocks.parent;
        expect(example).toBeDefined();
        const optional = optionalPaths(example);
        const documented = [...keyPaths(example)];
        const actual = keyPaths(live.body);
        const missing = documented.filter((p) => !actual.has(p) && !optional.has(p));
        const undocumented = [...actual].filter((p) => !documented.includes(p));
        expect({ route: s.heading, scope, missing, undocumented }).toEqual({
          route: s.heading,
          scope,
          missing: [],
          undocumented: [],
        });
      }
    }
  });
});
