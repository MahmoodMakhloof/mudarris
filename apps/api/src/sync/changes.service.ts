import { createHash } from 'node:crypto';
import { Inject, Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import { FeedRegistry } from './feed.registry';

export interface FeedChange {
  seq: number;
  entity: string;
  id: string;
  op: 'upsert' | 'delete';
  data: object | null;
}

export const permsKeyOf = (role: string, perms: string[]): string =>
  createHash('sha256')
    .update(`${role}:${[...perms].sort().join(',')}`)
    .digest('hex')
    .slice(0, 16);

@Injectable()
export class ChangesService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly registry: FeedRegistry,
  ) {}

  async changes(user: AccessClaims, after: number, limit: number) {
    const viewable = this.registry
      .all()
      .filter((e) => e.permission === null || user.role === 'owner' || user.perms.includes(e.permission));

    // Repeatable read: head, rows and hydration all see one snapshot.
    return withTenant(
      this.db,
      user.tid,
      async (trx) => {
        const state = await trx.selectFrom('tenant_sync_state').select('last_seq').where('tenant_id', '=', user.tid).executeTakeFirst();
        const head = state ? Number(state.last_seq) : 0;
        if (after > head) throw apiError(409, 'cursor_ahead', 'Cursor is ahead of the server; reset to 0');

        const rows = viewable.length
          ? await trx
              .selectFrom('sync_changes')
              .select(['seq', 'entity', 'entity_id', 'op'])
              .where('tenant_id', '=', user.tid)
              .where('seq', '>', String(after))
              .where('entity', 'in', viewable.map((e) => e.entity))
              .orderBy('seq')
              .limit(limit + 1)
              .execute()
          : [];
        const hasMore = rows.length > limit;
        const page = hasMore ? rows.slice(0, limit) : rows;
        const next = hasMore ? Number(page[page.length - 1].seq) : head;

        const idsByEntity = new Map<string, string[]>();
        for (const r of page) {
          if (r.op === 'upsert') idsByEntity.set(r.entity, [...(idsByEntity.get(r.entity) ?? []), r.entity_id]);
        }
        const hydrated = new Map<string, Map<string, object>>();
        for (const [entity, ids] of idsByEntity) {
          const fe = this.registry.get(entity);
          if (!fe) throw new Error(`feed bug: no registered feed entity for ${entity}`);
          hydrated.set(entity, await fe.load(trx, ids));
        }

        const changes: FeedChange[] = page.map((r) => {
          if (r.op === 'delete') return { seq: Number(r.seq), entity: r.entity, id: r.entity_id, op: 'delete', data: null };
          const data = hydrated.get(r.entity)?.get(r.entity_id);
          if (!data) throw new Error(`feed bug: ${r.entity}/${r.entity_id} upsert at seq ${r.seq} did not hydrate`);
          return { seq: Number(r.seq), entity: r.entity, id: r.entity_id, op: 'upsert', data };
        });
        return { changes, next, hasMore, permsKey: permsKeyOf(user.role, user.perms) };
      },
      { isolation: 'repeatable read' },
    );
  }
}
