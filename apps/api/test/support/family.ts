import type { INestApplication } from '@nestjs/common';
import request from 'supertest';
import type { AccessScope } from '../../src/common/access-scope';

/** Rotates the student's `scope` code as staff and redeems it: a fresh family device token. */
export async function familyToken(app: INestApplication, staffToken: string, studentId: string, scope: AccessScope): Promise<string> {
  const rot = await request(app.getHttpServer()).post(`/students/${studentId}/access-codes/${scope}/rotate`).set({ Authorization: `Bearer ${staffToken}` });
  if (rot.status !== 201) throw new Error(`rotate failed: ${rot.status} ${JSON.stringify(rot.body)}`);
  const r = await request(app.getHttpServer()).post('/family/redeem').send({ code: rot.body.code, deviceName: 'Test' });
  if (r.status !== 200) throw new Error(`redeem failed: ${r.status} ${JSON.stringify(r.body)}`);
  return r.body.deviceToken as string;
}

/** GET a family route with `Authorization: Family <token>`. */
export function familyGet(app: INestApplication, token: string, path: string, headers: Record<string, string> = {}) {
  return request(app.getHttpServer()).get(path).set({ Authorization: `Family ${token}`, ...headers });
}

/** Every object key at any depth (arrays traversed). */
export function deepKeys(obj: unknown): string[] {
  if (Array.isArray(obj)) return obj.flatMap(deepKeys);
  if (obj && typeof obj === 'object') return Object.entries(obj).flatMap(([k, v]) => [k, ...deepKeys(v)]);
  return [];
}

/** Every string value at any depth (arrays and object values traversed). */
export function deepStrings(obj: unknown): string[] {
  if (typeof obj === 'string') return [obj];
  if (Array.isArray(obj)) return obj.flatMap(deepStrings);
  if (obj && typeof obj === 'object') return Object.values(obj).flatMap(deepStrings);
  return [];
}

/** Exam mark fields (marks, not money): exempt from the money-string check, by key, by root path only (see `amountLeaks`). */
const MARK_KEYS = ['score', 'totalMarks', 'percent', 'marks', 'maxMarks'];
/** Root keys under which exam marks live: the home's `latestExam` (and a legacy `exams` wrapper). */
const EXAM_ROOTS = ['exams', 'latestExam'];
const MONEY_STRING = /^-?\d{1,10}\.\d{2}$/;

/**
 * Amount leaks in a student-scope body, as key paths. An amount KEY (`amountKeys`) is always a leak;
 * a money-looking string is a leak unless it sits under a mark key anchored on the root path:
 * path[0] in EXAM_ROOTS, or the whole body is an exams route response (`rootIsExam`). Ruling R4, tightened.
 */
export function amountLeaks(body: unknown, amountKeys: readonly string[], opts: { rootIsExam?: boolean } = {}): string[] {
  const out: string[] = [];
  const walk = (v: unknown, path: string[]): void => {
    if (typeof v === 'string') {
      const key = path[path.length - 1];
      const exempt = MARK_KEYS.includes(key) && (opts.rootIsExam === true || EXAM_ROOTS.includes(path[0]));
      if (MONEY_STRING.test(v) && !exempt) out.push(`${path.join('.')}=${v}`);
    } else if (Array.isArray(v)) v.forEach((x, i) => walk(x, [...path, String(i)]));
    else if (v && typeof v === 'object') {
      for (const [k, x] of Object.entries(v)) {
        if (amountKeys.includes(k)) out.push([...path, k].join('.'));
        walk(x, [...path, k]);
      }
    }
  };
  walk(body, []);
  return out;
}
