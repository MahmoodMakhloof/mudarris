import { z } from 'zod';
import { apiError } from './api-error';

/** Parses a request body; any failure becomes 400 validation_failed. */
export function parseBody<S extends z.ZodType>(schema: S, body: unknown): z.output<S> {
  const r = schema.safeParse(body);
  if (!r.success) {
    throw apiError(400, 'validation_failed', zodMessage(r.error, 'body'));
  }
  return r.data;
}

/** One human-readable line per issue: `path: message` (root issues use `root`). */
export function zodMessage(error: z.ZodError, root: string): string {
  return error.issues.map((i) => `${i.path.join('.') || root}: ${i.message}`).join('; ');
}
