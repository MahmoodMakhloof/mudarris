import { Injectable, OnModuleInit } from '@nestjs/common';
import { CommandRegistry } from '../sync/commands/command.registry';
import type { CommandContext } from '../sync/commands/command.types';
import { staff } from './money.helpers';
import { Repricer } from './repricer';

/** Payload fields (as parsed by the 2a handlers) that change what a student/group/tenant bills. */
const STUDENT_BILLING_FIELDS = ['groupId', 'discountType', 'discountValue', 'discountIsPercent', 'isPrivate', 'customMonthlyFee', 'joinDate'];
const GROUP_BILLING_FIELDS = ['billingMode', 'pricePerMonth', 'pricePerSession'];
const PROFILE_BILLING_FIELDS = ['siblingDiscountPercent', 'halfMonthThreshold'];

type Patch = { id?: string; fields: Record<string, unknown> };

const touches = (p: Patch, keys: string[]): boolean => keys.some((k) => p.fields[k] !== undefined);

/**
 * Repricing after the 2a edits that change billing (ruling R4). The 2a modules stay unaware of
 * money: the hooks live here and run inside the edit's savepoint, so the edit and its repricing
 * commit or roll back together.
 */
@Injectable()
export class MoneyHooks implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly repricer: Repricer,
  ) {}

  onModuleInit(): void {
    this.commands.afterApply('student.patch', async (ctx: CommandContext, payload) => {
      const p = payload as Patch;
      if (p.id && touches(p, STUDENT_BILLING_FIELDS)) await this.repricer.repriceStudent(ctx.trx, ctx.tenantId, p.id, 'student_changed', staff(ctx));
    });
    this.commands.afterApply('group.patch', async (ctx: CommandContext, payload) => {
      const p = payload as Patch;
      if (p.id && touches(p, GROUP_BILLING_FIELDS)) await this.repricer.repriceGroup(ctx.trx, ctx.tenantId, p.id, 'group_changed', staff(ctx));
    });
    this.commands.afterApply('profile.patch', async (ctx: CommandContext, payload) => {
      if (touches(payload as Patch, PROFILE_BILLING_FIELDS)) await this.repricer.repriceTenant(ctx.trx, ctx.tenantId, 'rules_changed', staff(ctx));
    });
  }
}
