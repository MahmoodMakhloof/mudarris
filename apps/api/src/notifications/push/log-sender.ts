import { Logger } from '@nestjs/common';
import type { PushMessage, PushResult, PushSender } from './push-sender';

/** PUSH_PROVIDER=log: logs the kind and tenant only (never the token, title or body) and reports success. */
export class LogPushSender implements PushSender {
  private readonly logger = new Logger('LogPushSender');

  send(m: PushMessage): Promise<PushResult> {
    this.logger.log(`push (log provider): kind=${m.data.kind ?? '?'} tenant=${m.data.tenantId ?? '?'}`);
    return Promise.resolve({ ok: true });
  }
}
