import { Injectable } from '@nestjs/common';
import type { AfterApplyHook, CommandHandler } from './command.types';

/** Feature modules register their command handlers at init (no multi-provider token, per R7). */
@Injectable()
export class CommandRegistry {
  private readonly handlers = new Map<string, CommandHandler<unknown>>();
  private readonly hooks = new Map<string, AfterApplyHook[]>();

  register<P>(h: CommandHandler<P>): void {
    if (this.handlers.has(h.type)) throw new Error(`command handler already registered: ${h.type}`);
    this.handlers.set(h.type, h as CommandHandler<unknown>);
  }

  get(type: string): CommandHandler<unknown> | undefined {
    return this.handlers.get(type);
  }

  /**
   * Adds a hook run after every applied `type` command (in registration order). The handler
   * may be registered later: modules initialise in any order.
   */
  afterApply(type: string, hook: AfterApplyHook): void {
    this.hooks.set(type, [...(this.hooks.get(type) ?? []), hook]);
  }

  hooksFor(type: string): AfterApplyHook[] {
    return this.hooks.get(type) ?? [];
  }

  /** Command types with at least one after-apply hook (used by the protocol-doc drift test). */
  hookedTypes(): string[] {
    return [...this.hooks.keys()].filter((t) => this.hooks.get(t)!.length > 0);
  }

  /** Every registered handler (used by the protocol-doc drift test). */
  all(): CommandHandler<unknown>[] {
    return [...this.handlers.values()];
  }
}
