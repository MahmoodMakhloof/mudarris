/** Which family member an access code / device belongs to. */
export type AccessScope = 'parent' | 'student';
export const ACCESS_SCOPES: readonly AccessScope[] = ['parent', 'student'];
export const isAccessScope = (v: unknown): v is AccessScope => ACCESS_SCOPES.includes(v as AccessScope);
