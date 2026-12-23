import { HttpException } from '@nestjs/common';

/** Throwable carrying the stable English snake_case `code` clients translate; `details` are numbers or ids the message needs. */
export function apiError(status: number, code: string, message = code, details?: Record<string, unknown>): HttpException {
  return new HttpException({ code, message, ...(details ? { details } : {}) }, status);
}
