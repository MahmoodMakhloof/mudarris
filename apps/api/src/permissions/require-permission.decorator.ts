import { SetMetadata } from '@nestjs/common';
import type { Permission } from './permission.enum';

export const REQUIRED_PERMISSIONS = 'requiredPermissions';
export const ANY_PERMISSIONS = 'anyPermissions';
export const AUTHENTICATED_ONLY = 'authenticatedOnly';

/** The caller must be the owner or hold every listed permission. */
export const RequirePermission = (...perms: Permission[]) => SetMetadata(REQUIRED_PERMISSIONS, perms);
/** Any logged-in staff may call this route (e.g. /auth/me, /auth/change-password). */
export const AuthenticatedOnly = () => SetMetadata(AUTHENTICATED_ONLY, true);
/**
 * The caller must be the owner or hold at least one listed permission. Several on the same target
 * (class + handler) each need one of their own; combined with @RequirePermission, both must hold.
 */
export const RequireAnyPermission = (...perms: Permission[]) => SetMetadata(ANY_PERMISSIONS, perms);
