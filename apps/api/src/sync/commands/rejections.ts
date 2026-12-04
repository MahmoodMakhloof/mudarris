import { HttpException } from '@nestjs/common';
import { CommandRejection } from './command.types';
import { mapPgError } from './pg-errors';

/**
 * CommandRejection, a 4xx HttpException from reused service code (R8), or a mapped pg
 * error; else null (= retry). 408 and 429 are transient (timeout / rate limit), so retry.
 * `log` is called with the SQLSTATE when a pg error is mapped.
 */
export function toRejection(err: unknown, log: (sqlState: string) => void = () => undefined): { code: string; message: string; details?: object } | null {
  if (err instanceof CommandRejection) return { code: err.code, message: err.message, ...(err.details ? { details: err.details } : {}) };
  if (err instanceof HttpException) {
    const status = err.getStatus();
    if (status < 400 || status >= 500 || status === 408 || status === 429) return null;
    const body = err.getResponse();
    const b = typeof body === 'object' && body !== null ? (body as { code?: unknown; error?: { code?: unknown } }) : {};
    const code = typeof b.code === 'string' ? b.code : typeof b.error?.code === 'string' ? b.error.code : 'validation_failed';
    return { code, message: err.message };
  }
  const mapped = mapPgError(err);
  if (mapped) log(String((err as { code: unknown }).code));
  return mapped;
}
