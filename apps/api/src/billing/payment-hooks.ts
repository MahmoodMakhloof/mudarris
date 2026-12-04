import { Injectable, Logger } from '@nestjs/common';
import type { PlanCode } from './plans';

export interface PaymentSucceededEvent {
  tenantId: string;
  paymentId: string;
  kind: 'initial' | 'renewal' | 'upgrade';
  planCode: PlanCode;
  amountEgp: string;
}

/** Runs after the webhook transaction commits (e.g. the referral reward, Task 7). */
export interface PaymentSucceededHook {
  onPaymentSucceeded(e: PaymentSucceededEvent): Promise<void>;
}

/** Later tasks call `register` from onModuleInit; a failing hook never fails the webhook. */
@Injectable()
export class PaymentSucceededHooks {
  private readonly log = new Logger('PaymentSucceededHooks');
  private readonly hooks: PaymentSucceededHook[] = [];

  register(h: PaymentSucceededHook): void {
    this.hooks.push(h);
  }

  async run(e: PaymentSucceededEvent): Promise<void> {
    for (const h of this.hooks) {
      try {
        await h.onPaymentSucceeded(e);
      } catch (err) {
        this.log.error(`payment-succeeded hook failed for payment ${e.paymentId}: ${err instanceof Error ? err.message : 'error'}`);
      }
    }
  }
}
