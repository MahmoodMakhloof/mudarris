import { Injectable, OnModuleInit } from '@nestjs/common';
import { CommandRegistry } from '../sync/commands/command.registry';
import { OnboardingService } from './onboarding.service';

/**
 * Milestones as after-apply hooks (inside the command savepoint, never on replay). The hooks
 * never throw: OnboardingService isolates its own failures.
 */
@Injectable()
export class OnboardingHooks implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly onboarding: OnboardingService,
  ) {}

  onModuleInit(): void {
    this.commands.afterApply('group.create', async (ctx) => {
      await this.onboarding.reachSafe(ctx.trx, ctx.tenantId, 'group_created');
    });
    this.commands.afterApply('attendance.mark', async (ctx) => {
      await this.onboarding.reachSafe(ctx.trx, ctx.tenantId, 'attendance_taken');
    });
    // Every path that can add an active student (create, converted registration, re-activation).
    for (const type of ['student.create', 'pending_registration.convert', 'student.patch']) {
      this.commands.afterApply(type, async (ctx) => {
        await this.onboarding.studentsChanged(ctx.trx, ctx.tenantId);
      });
    }
  }
}
