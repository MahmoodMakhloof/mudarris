import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { addMonths } from '../../src/common/dates';
import { invoiceId } from '../../src/money/money-ids';
import type { TestDb } from './db';
import { cmd, postCommands } from './sync';

/** The Africa/Cairo calendar month now, shifted by `offset` months (YYYY-MM). */
export function currentCairoMonth(offset = 0): string {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit' }).formatToParts(new Date());
  const get = (t: string) => parts.find((p) => p.type === t)!.value;
  return addMonths(`${get('year')}-${get('month')}`, offset);
}

const cardCode = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

/**
 * A group priced `price` (monthly by default, else per session) and one student in it who
 * joined a year ago (so the current months are full months), created through commands.
 */
export async function seedBillableStudent(
  app: INestApplication,
  token: string,
  opts: { price: string; mode?: 'monthly' | 'per_session'; joinDate?: string },
): Promise<{ studentId: string; groupId: string }> {
  const groupId = randomUUID();
  const studentId = randomUUID();
  const mode = opts.mode ?? 'monthly';
  const pricing = mode === 'monthly' ? { pricePerMonth: opts.price } : { billingMode: 'per_session', pricePerSession: opts.price };
  const { body } = await postCommands(app, token, [
    cmd('group.create', { id: groupId, name: `G ${groupId.slice(0, 6)}`, subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', ...pricing }),
    cmd('student.create', { id: studentId, cardCode: cardCode(), name: 'Student', groupId, joinDate: opts.joinDate ?? `${currentCairoMonth(-12)}-01` }),
  ]);
  for (const r of body.results) if (r.status !== 'applied') throw new Error(`seedBillableStudent failed: ${JSON.stringify(r)}`);
  return { studentId, groupId };
}

export interface InvoiceRow {
  id: string;
  student_id: string;
  month: string;
  status: string;
  gross: string;
  discount: string;
  net: string;
  collected: string;
  overpaid: string;
  origin: string;
  last_reopen_ts: Date | null;
}

/** The (student, month) invoice read as the DB owner (bypasses RLS), or undefined. */
export async function invoiceOf(tdb: TestDb, tenantId: string, studentId: string, month: string): Promise<InvoiceRow | undefined> {
  const { rows } = await tdb.owner.query<InvoiceRow>(
    `select id, student_id, month, status, gross, discount, net, collected, overpaid, origin, last_reopen_ts
       from invoices where tenant_id = $1 and id = $2`,
    [tenantId, invoiceId(studentId, month)],
  );
  return rows[0];
}
