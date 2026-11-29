import { createParamDecorator, ExecutionContext, UnauthorizedException } from '@nestjs/common';

/** Injects the tenant id (`tid` claim) of the authenticated user. */
export const TenantId = createParamDecorator((_data: unknown, ctx: ExecutionContext): string => {
  const req = ctx.switchToHttp().getRequest<{ user?: { tid?: string } }>();
  const tid = req.user?.tid;
  if (!tid) throw new UnauthorizedException({ code: 'unauthorized', message: 'Authentication required' });
  return tid;
});
