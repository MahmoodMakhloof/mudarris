import { Injectable, PipeTransform } from '@nestjs/common';
import { z } from 'zod';
import { apiError } from './api-error';

export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === 'string' && UUID_RE.test(v);

/** Command-payload uuid: validated, then lowercased so ids are canonical server-side. */
export const zUuid = z.string().regex(UUID_RE, 'must be a uuid').toLowerCase();

/** Route-param pipe: anything that is not a uuid cannot name an entity, so it is 404 not_found (never 400). */
@Injectable()
export class ParseUuidOr404Pipe implements PipeTransform<string, string> {
  constructor(private readonly entity = 'Resource') {}

  transform(value: string): string {
    if (!isUuid(value)) throw apiError(404, 'not_found', `${this.entity} not found`);
    return value;
  }
}
