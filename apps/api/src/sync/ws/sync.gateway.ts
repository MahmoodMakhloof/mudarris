import { Inject, Injectable, Logger, OnModuleDestroy, Optional } from '@nestjs/common';
import { OnGatewayConnection, WebSocketGateway } from '@nestjs/websockets';
import { Kysely } from 'kysely';
import type { WebSocket } from 'ws';
import { loadAccessUser, membershipMatchesClaims } from '../../auth/access-check';
import { AccessClaims, TokensService } from '../../auth/tokens';
import { KYSELY } from '../../db/kysely';
import type { DB } from '../../db/schema';
import { withTenant } from '../../tenancy/with-tenant';
import { SyncHub } from './sync-hub';

export const SYNC_WS_AUTH_TIMEOUT_MS = Symbol('SYNC_WS_AUTH_TIMEOUT_MS');
const DEFAULT_AUTH_TIMEOUT_MS = 5000;
const CLOSE_UNAUTHORIZED = 4401;

/** Pure "pull now" nudges: data never travels over the socket. */
@Injectable()
@WebSocketGateway({ path: '/sync/ws' })
export class SyncGateway implements OnGatewayConnection, OnModuleDestroy {
  private readonly log = new Logger(SyncGateway.name);
  private readonly sockets = new Set<WebSocket>();
  private readonly authTimeoutMs: number;

  constructor(
    private readonly tokens: TokensService,
    private readonly hub: SyncHub,
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Optional() @Inject(SYNC_WS_AUTH_TIMEOUT_MS) authTimeoutMs?: number,
  ) {
    this.authTimeoutMs = authTimeoutMs ?? DEFAULT_AUTH_TIMEOUT_MS;
  }

  handleConnection(client: WebSocket): void {
    this.sockets.add(client);
    let unsubscribe: (() => void) | undefined;
    let expiry: NodeJS.Timeout | undefined;
    let gotFirstFrame = false;
    let closed = false;

    const reject = () => {
      if (client.readyState === client.OPEN || client.readyState === client.CONNECTING) client.close(CLOSE_UNAUTHORIZED, 'unauthorized');
    };
    const authTimer = setTimeout(reject, this.authTimeoutMs);
    client.on('error', () => undefined);
    client.on('close', () => {
      closed = true;
      this.sockets.delete(client);
      clearTimeout(authTimer);
      if (expiry) clearTimeout(expiry);
      unsubscribe?.();
    });

    client.on('message', (data, isBinary) => {
      if (gotFirstFrame) return; // inbound frames after auth are ignored
      gotFirstFrame = true;
      clearTimeout(authTimer);
      void this.authenticate(data, isBinary)
        .then(async (claims) => {
          if (!claims || closed) return reject();
          const off = await this.hub.subscribe(claims.tid, (seq) => {
            if (client.readyState === client.OPEN) client.send(JSON.stringify({ type: 'changes', seq }));
          });
          if (closed) return off();
          unsubscribe = off;
          const seq = await this.tenantSeq(claims.tid);
          if (closed) return;
          client.send(JSON.stringify({ type: 'hello', seq }));
          const ms = Math.max(0, claims.exp * 1000 - Date.now());
          expiry = setTimeout(reject, ms);
        })
        .catch((e: unknown) => {
          this.log.warn(`ws auth failed: ${e instanceof Error ? e.message : String(e)}`);
          reject();
        });
    });
  }

  private async authenticate(data: unknown, isBinary: boolean): Promise<(AccessClaims & { exp: number }) | null> {
    if (isBinary) return null;
    let frame: { type?: unknown; token?: unknown };
    try {
      frame = JSON.parse(String(data));
    } catch {
      return null;
    }
    if (!frame || frame.type !== 'auth' || typeof frame.token !== 'string') return null;
    let claims: AccessClaims & { exp?: number };
    try {
      claims = this.tokens.verifyAccess(frame.token);
    } catch {
      return null;
    }
    if (typeof claims.exp !== 'number' || typeof claims.sub !== 'string' || typeof claims.tid !== 'string') return null;
    const user = await loadAccessUser(this.db, claims.sub);
    if (!user || !membershipMatchesClaims(user, claims)) return null;
    return claims as AccessClaims & { exp: number };
  }

  private tenantSeq(tenantId: string): Promise<number> {
    return withTenant(this.db, tenantId, async (trx) => {
      const s = await trx.selectFrom('tenant_sync_state').select('last_seq').where('tenant_id', '=', tenantId).executeTakeFirst();
      return s ? Number(s.last_seq) : 0;
    });
  }

  onModuleDestroy(): void {
    for (const s of this.sockets) s.terminate();
    this.sockets.clear();
  }
}
