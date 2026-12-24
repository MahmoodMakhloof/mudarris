// Generates test/fixtures/id_vectors.json: golden natural-key ids computed with the API's own
// `uuid` dependency (uuid@11.1.1, the version in apps/api/package.json).
//
// `uuid` is resolved from the CURRENT directory, so run it from apps/api (with its node_modules) or,
// in a worktree without node_modules, from a scratch directory holding only uuid@11.1.1:
//
//   mkdir /tmp/uuidvec && cd /tmp/uuidvec && npm init -y >/dev/null && npm i uuid@11.1.1
//   node <repo>/packages/mudarris_api/tool/gen_id_vectors.mjs > <repo>/packages/mudarris_api/test/fixtures/id_vectors.json
//
// The namespaces are read from the API sources (not retyped) and each id below mirrors its API
// function exactly: src/sessions/session-ids.ts, src/money/money-ids.ts, src/exams/exam-ids.ts.
//
// The name-string templates in `fns` below are COPIES: whenever this generator is re-run, diff them
// against apps/api/src/sessions/session-ids.ts, src/money/money-ids.ts and src/exams/exam-ids.ts
// first, or the fixture will silently pin a drifted id.
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(join(process.cwd(), 'noop.js'));
const { v5 } = require('uuid');
const uuidVersion = require('uuid/package.json').version;

const apiSrc = join(dirname(fileURLToPath(import.meta.url)), '../../../apps/api/src');
function ns(file, name) {
  const m = readFileSync(join(apiSrc, file), 'utf8').match(new RegExp(`export const ${name} = '([0-9a-f-]{36})'`));
  if (!m) throw new Error(`${name} not found in ${file}`);
  return m[1];
}
const SESSION_ID_NAMESPACE = ns('sessions/session-ids.ts', 'SESSION_ID_NAMESPACE');
const MONEY_ID_NAMESPACE = ns('money/money-ids.ts', 'MONEY_ID_NAMESPACE');
const EXAM_ID_NAMESPACE = ns('exams/exam-ids.ts', 'EXAM_ID_NAMESPACE');

const lc = (s) => s.toLowerCase();
const fns = {
  sessionRowId: (kind, studentId, groupId, date) =>
    v5(`${kind}|${lc(studentId)}|${lc(groupId)}|${date}`, SESSION_ID_NAMESPACE),
  classDayId: (groupId, date) => v5(`class|${lc(groupId)}|${date}`, SESSION_ID_NAMESPACE),
  invoiceId: (studentId, month) => v5(`invoice|${lc(studentId)}|${month}`, MONEY_ID_NAMESPACE),
  calendarRowId: (month) => v5(`billing_calendar|${month}`, MONEY_ID_NAMESPACE),
  restoreEventId: (commandId, eventId) => v5(`${lc(commandId)}|${lc(eventId)}`, MONEY_ID_NAMESPACE),
  examQuestionId: (examId, bankQuestionId) =>
    v5(`exam_question|${lc(examId)}|${lc(bankQuestionId)}`, EXAM_ID_NAMESPACE),
  examResultId: (examId, studentId) => v5(`exam_result|${lc(examId)}|${lc(studentId)}`, EXAM_ID_NAMESPACE),
};

// Mixed-case ids on purpose: the API lowercases them before hashing.
const A = '0192F3A4-0000-7000-8000-0000000000aA';
const B = '0192f3a4-0000-7000-8000-0000000000BB';
const C = '35FB7514-0876-43C2-B873-091AC91B1A3A';
const D = 'e7c1A2b3-4D5e-7f60-9a1B-c2D3e4F5a6B7';

const cases = {
  sessionRowId: [
    ['attendance', A, B, '2026-12-01'],
    ['homework', A, B, '2026-12-01'],
    ['attendance', C, D, '2027-02-28'],
  ],
  classDayId: [
    [A, '2026-12-01'],
    [D, '2027-01-31'],
  ],
  invoiceId: [
    [A, '2026-12'],
    [C, '2027-01'],
    [D, '2026-09'],
  ],
  calendarRowId: [['2026-12'], ['2027-01'], ['2025-09']],
  restoreEventId: [
    [A, B],
    [B, A],
    [C, D],
  ],
  examQuestionId: [
    [A, B],
    [C, D],
    [D, C],
  ],
  examResultId: [
    [A, B],
    [C, D],
    [D, C],
  ],
};

const vectors = [];
for (const [fn, list] of Object.entries(cases)) {
  for (const args of list) vectors.push({ fn, args, expected: fns[fn](...args) });
}
process.stdout.write(
  JSON.stringify(
    { generator: 'packages/mudarris_api/tool/gen_id_vectors.mjs', uuid: uuidVersion,
      namespaces: { SESSION_ID_NAMESPACE, MONEY_ID_NAMESPACE, EXAM_ID_NAMESPACE }, vectors },
    null,
    2,
  ) + '\n',
);
