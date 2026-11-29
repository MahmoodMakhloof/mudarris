import { SetMetadata } from '@nestjs/common';

export const IS_PUBLIC = 'isPublic';
/** Opts a route out of the global JwtGuard + PermissionGuard (health, signup, login, ...). */
export const Public = () => SetMetadata(IS_PUBLIC, true);
