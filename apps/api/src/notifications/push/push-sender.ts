/** Push transport. Bound to FcmHttpV1Sender (PUSH_PROVIDER=fcm) or LogPushSender; tests bind FakePushSender. */
export const PUSH_SENDER = Symbol('PUSH_SENDER');

export interface PushMessage {
  token: string;
  title: string;
  body: string;
  /** All values are strings; never amounts. */
  data: Record<string, string>;
  channelId: 'money' | 'school' | 'staff';
  /** = notificationId: a resend replaces the same banner (android tag + collapse_key). */
  collapseKey: string;
}

/** `error` never contains the push token. */
export type PushResult =
  | { ok: true }
  | { ok: false; kind: 'dead'; error: string } // token gone: prune
  | { ok: false; kind: 'retry'; error: string; retryAfterMs?: number } // 429/5xx/network/timeout/401
  | { ok: false; kind: 'fatal'; error: string }; // bad message: no retry, token kept

export interface PushSender {
  send(m: PushMessage): Promise<PushResult>;
}
