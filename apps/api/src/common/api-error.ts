import { HttpException } from '@nestjs/common';

/** Throwable carrying the stable English snake_case `code` clients translate. */
export function apiError(status: number, code: string, message = code): HttpException {
  return new HttpException({ code, message }, status);
}
