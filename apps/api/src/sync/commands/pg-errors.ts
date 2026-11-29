/**
 * Postgres errors that mean "this command is invalid" (stored as a rejection), by
 * SQLSTATE. Anything not listed is treated as transient (`retry`). Messages are
 * generic on purpose: constraint and table names never reach clients.
 *
 * Every class-22 SQLSTATE (data_exception: out-of-range dates, bad formats, numeric
 * overflow, ...) is a property of the payload, so it can never succeed on retry and
 * must not wedge a device outbox: all of them map to `validation_failed`.
 */
const PG_REJECTIONS: Record<string, { code: string; message: string }> = {
  '23503': { code: 'not_found', message: 'A referenced entity does not exist' }, // foreign_key_violation
  '23514': { code: 'validation_failed', message: 'A value violates a constraint' }, // check_violation
  '23502': { code: 'validation_failed', message: 'A required value is missing' }, // not_null_violation
  '22P02': { code: 'validation_failed', message: 'A value has an invalid format' }, // invalid_text_representation
  '23505': { code: 'already_exists', message: 'The entity already exists' }, // unique_violation
};

const DATA_EXCEPTION = { code: 'validation_failed', message: 'A value is invalid or out of range' };

export function mapPgError(err: unknown): { code: string; message: string } | null {
  if (typeof err !== 'object' || err === null) return null;
  const sqlState = (err as { code?: unknown }).code;
  if (typeof sqlState !== 'string' || !/^[0-9A-Z]{5}$/.test(sqlState)) return null;
  return PG_REJECTIONS[sqlState] ?? (sqlState.startsWith('22') ? DATA_EXCEPTION : null);
}
