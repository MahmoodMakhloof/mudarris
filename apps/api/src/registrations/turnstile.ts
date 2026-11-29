import { Injectable, Logger } from '@nestjs/common';
import { Inject } from '@nestjs/common';
import { ENV, type Env } from '../config/env.module';

export const TURNSTILE_VERIFIER = Symbol('TURNSTILE_VERIFIER');

export interface TurnstileVerifier {
  verify(token: string, ip: string): Promise<boolean>;
}

const SITEVERIFY_URL = 'https://challenges.cloudflare.com/turnstile/v0/siteverify';

/** Verifies a Turnstile response token with Cloudflare; any error counts as a failed challenge. */
@Injectable()
export class CloudflareTurnstileVerifier implements TurnstileVerifier {
  private readonly logger = new Logger(CloudflareTurnstileVerifier.name);

  constructor(@Inject(ENV) private readonly env: Env) {}

  async verify(token: string, ip: string): Promise<boolean> {
    try {
      const res = await fetch(SITEVERIFY_URL, {
        method: 'POST',
        headers: { 'content-type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ secret: this.env.TURNSTILE_SECRET ?? '', response: token, remoteip: ip }),
        signal: AbortSignal.timeout(5_000),
      });
      if (!res.ok) return false;
      const json = (await res.json()) as { success?: boolean };
      return json.success === true;
    } catch (err) {
      this.logger.warn(`turnstile verification failed: ${(err as Error).message}`);
      return false;
    }
  }
}
