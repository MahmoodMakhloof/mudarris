import type { ColumnType, Generated } from 'kysely';

type Timestamp = ColumnType<Date, Date | string | undefined, Date | string>;
type Uuid = string;

export interface TenantsTable {
  id: Uuid;
  slug: string | null;
  display_name: string;
  status: Generated<'trial' | 'active' | 'past_due' | 'suspended'>;
  created_at: Timestamp;
}

export interface StaffUsersTable {
  id: Uuid;
  email: string;
  password_hash: string;
  display_name: string;
  must_change_password: Generated<boolean>;
  created_at: Timestamp;
}

export interface MembershipsTable {
  id: Uuid;
  tenant_id: Uuid;
  user_id: Uuid;
  role: 'owner' | 'supervisor' | 'cashier' | 'assistant';
  permissions: Generated<string[]>;
  status: Generated<string>;
}

export interface RefreshTokensTable {
  id: Uuid;
  user_id: Uuid;
  family_id: Uuid;
  token_hash: Buffer;
  expires_at: Date | string;
  rotated_at: Date | string | null;
  revoked_at: Date | string | null;
  device_name: string | null;
}

export interface StudentsTable {
  id: Uuid;
  tenant_id: Uuid;
  name: string;
  card_code: string;
  created_at: Timestamp;
}

export interface AccessCodesTable {
  id: Uuid;
  tenant_id: Uuid;
  student_id: Uuid;
  scope: 'parent' | 'student';
  code_hmac: Buffer;
  code_enc: Buffer;
  active: Generated<boolean>;
  created_at: Timestamp;
  rotated_at: Date | string | null;
}

export interface FamilyDevicesTable {
  id: Uuid;
  tenant_id: Uuid;
  access_code_id: Uuid;
  token_hash: Buffer;
  device_name: string | null;
  last_seen_at: Date | string | null;
  revoked_at: Date | string | null;
}

export interface AuditLogTable {
  id: Uuid;
  tenant_id: Uuid | null;
  actor_type: string;
  actor_id: Uuid | null;
  action: string;
  entity: string;
  entity_id: Uuid | null;
  data: unknown | null;
  at: Timestamp;
}

export interface DB {
  tenants: TenantsTable;
  staff_users: StaffUsersTable;
  memberships: MembershipsTable;
  refresh_tokens: RefreshTokensTable;
  students: StudentsTable;
  access_codes: AccessCodesTable;
  family_devices: FamilyDevicesTable;
  audit_log: AuditLogTable;
}
