-- Composite tenant-scoped FKs: a row can only reference a parent in its own tenant.
ALTER TABLE students ADD CONSTRAINT students_tenant_id_id_key UNIQUE (tenant_id, id);
ALTER TABLE access_codes ADD CONSTRAINT access_codes_tenant_id_id_key UNIQUE (tenant_id, id);

ALTER TABLE access_codes DROP CONSTRAINT access_codes_student_id_fkey;
ALTER TABLE access_codes ADD CONSTRAINT access_codes_tenant_student_fkey
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id);

ALTER TABLE family_devices DROP CONSTRAINT family_devices_access_code_id_fkey;
ALTER TABLE family_devices ADD CONSTRAINT family_devices_tenant_access_code_fkey
  FOREIGN KEY (tenant_id, access_code_id) REFERENCES access_codes (tenant_id, id);
