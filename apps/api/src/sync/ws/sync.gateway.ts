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
/** Ping interval; a socket that has not answered the previous ping by the next tick is terminated. */
export const SYNC_WS_HEARTBEAT_MS = Symbol('SYNC_WS_HEARTBEAT_MS');
export const DEFAULT_AUTH_TIMEOUT_MS = 5000;
export const DEFAULT_HEARTBEAT_MS = 30_000;
const CLOSE_UNAUTHORIZED = 4401;
const CLOSE_INTERNAL = 1011;

/** Pure "pull now" nudges: data never travels over the socket. */
@Injectable()
@WebSocketGateway({ path: '/sync/ws', maxPayload: 4096 })
export class SyncGateway implements OnGatewayConnection, OnModuleDestroy {
  private readonly log = new Logger(SyncGateway.name);
  private readonly sockets = new Set<WebSocket>();
  private readonly authTimeoutMs: number;
  private readonly heartbeatMs: number;

  constructor(
    private readonly tokens: TokensService,
    private readonly hub: SyncHub,
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Optional() @Inject(SYNC_WS_AUTH_TIMEOUT_MS) authTimeoutMs?: number,
    @Optional() @Inject(SYNC_WS_HEARTBEAT_MS) heartbeatMs?: number,
  ) {
    this.authTimeoutMs = authTimeoutMs ?? DEFAULT_AUTH_TIMEOUT_MS;
    this.heartbeatMs = heartbeatMs ?? DEFAULT_HEARTBEAT_MS;
  }

  handleConnection(client: WebSocket): void {
    this.sockets.add(client);
    let unsubscribe: (() => void) | undefined;
    let expiry: NodeJS.Timeout | undefined;
    let gotFirstFrame = false;
    let closed = false;

    const closeWith = (code: number, reason: string) => {
      if (client.readyState === client.OPEN || client.readyState === client.CONNECTING) client.close(code, reason);
    };
    const reject = () => closeWith(CLOSE_UNAUTHORIZED, 'unauthorized');
    // Runs until `hello` is sent, so a hung DB/Redis step still closes the socket.
    const authTimer = setTimeout(reject, this.authTimeoutMs);
    // Heartbeat: half-open sockets (phone lost network, NAT dropped the mapping) never
    // send a close, so ping every interval and terminate a socket that missed the last pong.
    let alive = true;
    client.on('pong', () => {
      alive = true;
    });
    const heartbeat = setInterval(() => {
      if (!alive) return client.terminate();
      alive = false;
      try {
        client.ping();
      } catch {
        client.terminate();
      }
    }, this.heartbeatMs);
    heartbeat.unref();
    client.on('error', () => undefined);
    client.on('close', () => {
      closed = true;
      this.sockets.delete(client);
      clearTimeout(authTimer);
      clearInterval(heartbeat);
      if (expiry) clearTimeout(expiry);
      unsubscribe?.();
    });

    client.on('message', (data, isBinary) => {
      if (gotFirstFrame) return; // inbound frames after auth are ignored
      gotFirstFrame = true;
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
          clearTimeout(authTimer);
          const ms = Math.max(0, claims.exp * 1000 - Date.now());
          expiry = setTimeout(reject, ms);
        })
        .catch((e: unknown) => {
          this.log.warn(`ws auth failed: ${e instanceof Error ? e.message : String(e)}`);
          closeWith(CLOSE_INTERNAL, 'internal error'); // not a credentials problem: the client should just reconnect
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
    // R14: a user who still has to change their password gets no live channel.
    if (!user || user.must_change_password || !membershipMatchesClaims(user, claims)) return null;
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
