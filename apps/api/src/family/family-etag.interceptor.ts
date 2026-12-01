import { createHash } from 'node:crypto';
import { CallHandler, ExecutionContext, Injectable, NestInterceptor } from '@nestjs/common';
import { map, Observable } from 'rxjs';
import type { AccessScope } from '../common/access-scope';
import { canonicalJson } from '../common/canonical-json';
import type { FamilyContext } from './family-auth.guard';

export const FAMILY_ETAG_VERSION = 'f1';

/** `"f1.<22 chars>"`: the scope is part of the hash so a student never matches a parent's ETag. */
export function familyEtag(scope: AccessScope, body: unknown): string {
  const h = createHash('sha256').update(`${FAMILY_ETAG_VERSION}|${scope}|${canonicalJson(body)}`).digest('base64url').slice(0, 22);
  return `"${FAMILY_ETAG_VERSION}.${h}"`;
}

/** If-None-Match as a comma list; `W/` ignored, `*` matches. */
export function ifNoneMatchHits(header: string | undefined, etag: string): boolean {
  if (!header) return false;
  return header.split(',').some((raw) => {
    const t = raw.trim().replace(/^W\//, '');
    return t === '*' || t === etag;
  });
}

interface Res {
  status(code: number): unknown;
  setHeader(k: string, v: string): unknown;
}

/** ETag + `Cache-Control: private, no-cache` + `Vary: Authorization`; 304 with an empty body on a match. */
@Injectable()
export class FamilyEtagInterceptor implements NestInterceptor {
  intercept(ctx: ExecutionContext, next: CallHandler): Observable<unknown> {
    const http = ctx.switchToHttp();
    const req = http.getRequest<{ family: FamilyContext; headers: Record<string, string | undefined> }>();
    const res = http.getResponse<Res>();
    return next.handle().pipe(
      map((body) => {
        const etag = familyEtag(req.family.scope, body);
        res.setHeader('ETag', etag);
        res.setHeader('Cache-Control', 'private, no-cache');
        res.setHeader('Vary', 'Authorization');
        if (ifNoneMatchHits(req.headers['if-none-match'], etag)) {
          res.status(304);
          return undefined;
        }
        return body;
      }),
    );
  }
}
