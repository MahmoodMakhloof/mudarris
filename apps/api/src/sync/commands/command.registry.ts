import { Injectable } from '@nestjs/common';
import type { CommandHandler } from './command.types';

/** Feature modules register their command handlers at init (no multi-provider token, per R7). */
@Injectable()
export class CommandRegistry {
  private readonly handlers = new Map<string, CommandHandler<unknown>>();

  register<P>(h: CommandHandler<P>): void {
    if (this.handlers.has(h.type)) throw new Error(`command handler already registered: ${h.type}`);
    this.handlers.set(h.type, h as CommandHandler<unknown>);
  }

  get(type: string): CommandHandler<unknown> | undefined {
    return this.handlers.get(type);
  }

  /** Every registered handler (used by the protocol-doc drift test). */
  all(): CommandHandler<unknown>[] {
    return [...this.handlers.values()];
  }
}
