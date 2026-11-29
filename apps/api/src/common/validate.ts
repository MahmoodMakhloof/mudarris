import { z } from 'zod';
import { apiError } from './api-error';

/** Parses a request body; any failure becomes 400 validation_failed. */
export function parseBody<S extends z.ZodType>(schema: S, body: unknown): z.output<S> {
  const r = schema.safeParse(body);
  if (!r.success) {
    const msg = r.error.issues.map((i) => `${i.path.join('.') || 'body'}: ${i.message}`).join('; ');
    throw apiError(400, 'validation_failed', msg);
  }
  return r.data;
}
