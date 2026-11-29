/**
 * Postgres errors that mean "this command is invalid" (stored as a rejection), by
 * SQLSTATE. Anything not listed is treated as transient (`retry`). Messages are
 * generic on purpose: constraint and table names never reach clients.
 */
const PG_REJECTIONS: Record<string, { code: string; message: string }> = {
  '23503': { code: 'not_found', message: 'A referenced entity does not exist' }, // foreign_key_violation
  '23514': { code: 'validation_failed', message: 'A value violates a constraint' }, // check_violation
  '22P02': { code: 'validation_failed', message: 'A value has an invalid format' }, // invalid_text_representation
  '23505': { code: 'already_exists', message: 'The entity already exists' }, // unique_violation
};

export function mapPgError(err: unknown): { code: string; message: string } | null {
  if (typeof err !== 'object' || err === null) return null;
  const sqlState = (err as { code?: unknown }).code;
  return typeof sqlState === 'string' ? (PG_REJECTIONS[sqlState] ?? null) : null;
}
