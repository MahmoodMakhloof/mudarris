import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';

/** In-handler owner check for billing mutations and owner-only reads: 403 `forbidden` otherwise. */
export function requireOwner(actor: Pick<AccessClaims, 'role'>): void {
  if (actor.role !== 'owner') throw apiError(403, 'forbidden');
}
