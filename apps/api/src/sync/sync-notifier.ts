import { Injectable } from '@nestjs/common';

export const SYNC_NOTIFIER = Symbol('SYNC_NOTIFIER');

/** Told after a commit that advanced a tenant's seq. Must not throw or block. */
export interface SyncNotifier {
  changed(tenantId: string, seq: number): void;
}

/** Default binding until the Redis fan-out (Task 10) replaces it. */
@Injectable()
export class NoopSyncNotifier implements SyncNotifier {
  changed(): void {}
}
