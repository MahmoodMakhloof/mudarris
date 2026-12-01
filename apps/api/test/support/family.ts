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
