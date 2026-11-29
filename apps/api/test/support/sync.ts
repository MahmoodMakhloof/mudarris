import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import type { CommandInput, CommandResult } from '../../src/sync/commands/command.types';

export type { CommandInput, CommandResult };

/** Signs up a fresh teacher (new tenant, owner membership) and returns its identifiers. */
export async function signupTeacher(
  app: INestApplication,
  email: string,
  headers: Record<string, string> = {},
): Promise<{ accessToken: string; tenantId: string; userId: string }> {
  const r = await request(app.getHttpServer())
    .post('/auth/signup')
    .set(headers)
    .send({ email, password: 'secret123', displayName: 'Owner', teacherName: 'Teacher' });
  if (r.status !== 201) throw new Error(`signupTeacher failed: ${r.status} ${JSON.stringify(r.body)}`);
  return { accessToken: r.body.accessToken, tenantId: r.body.tenant.id, userId: r.body.user.id };
}

/** Builds one command envelope (fresh uuid v4 id and now() unless given). */
export function cmd(type: string, payload: object, opts: { commandId?: string; clientTs?: string } = {}): CommandInput {
  return { commandId: opts.commandId ?? randomUUID(), type, payload, clientTs: opts.clientTs ?? new Date().toISOString() };
}

/** POST /sync/commands as `token`. */
export async function postCommands(
  app: INestApplication,
  token: string,
  commands: CommandInput[],
): Promise<{ status: number; body: { results: CommandResult[]; seq: number } }> {
  const r = await request(app.getHttpServer()).post('/sync/commands').set({ Authorization: `Bearer ${token}` }).send({ commands });
  return { status: r.status, body: r.body };
}
