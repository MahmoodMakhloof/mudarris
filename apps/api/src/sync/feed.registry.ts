import { Injectable } from '@nestjs/common';
import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import type { Permission } from '../permissions/permission.enum';

/** One synced entity type (entity name = table name) that the change feed can hydrate. */
export interface FeedEntity {
  entity: string;
  /** Permission needed to receive this entity; null = any authenticated staff. */
  permission: Permission | null;
  /** Returns the same camelCase view the REST read returns, keyed by id. */
  load(trx: Transaction<DB>, ids: string[]): Promise<Map<string, object>>;
}

/** Multi-provider style registry: feature modules register their FeedEntity at init. */
export const FEED_ENTITIES = Symbol('FEED_ENTITIES');

@Injectable()
export class FeedRegistry {
  private readonly entities = new Map<string, FeedEntity>();

  register(e: FeedEntity): void {
    if (this.entities.has(e.entity)) throw new Error(`feed entity already registered: ${e.entity}`);
    this.entities.set(e.entity, e);
  }

  get(entity: string): FeedEntity | undefined {
    return this.entities.get(entity);
  }

  all(): FeedEntity[] {
    return [...this.entities.values()];
  }
}
