import { SetMetadata } from '@nestjs/common';
import type { Permission } from './permission.enum';

export const REQUIRED_PERMISSIONS = 'requiredPermissions';
export const AUTHENTICATED_ONLY = 'authenticatedOnly';

/** The caller must be the owner or hold every listed permission. */
export const RequirePermission = (...perms: Permission[]) => SetMetadata(REQUIRED_PERMISSIONS, perms);
/** Any logged-in staff may call this route (e.g. /auth/me, /auth/change-password). */
export const AuthenticatedOnly = () => SetMetadata(AUTHENTICATED_ONLY, true);
