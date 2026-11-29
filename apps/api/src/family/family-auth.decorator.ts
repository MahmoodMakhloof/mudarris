import { applyDecorators, UseGuards } from '@nestjs/common';
import { Public } from '../auth/public.decorator';
import { FamilyAuthGuard } from './family-auth.guard';

/**
 * Class-level marker for Family-app controllers: opts out of the staff JwtGuard/PermissionGuard
 * and requires a valid `Authorization: Family <deviceToken>` on every route of the class.
 */
export const FamilyAuthenticated = () => applyDecorators(Public(), UseGuards(FamilyAuthGuard));
