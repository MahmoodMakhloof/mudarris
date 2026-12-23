-- Every attendance mark, homework mark and payment looks up the phones of that one student
-- (NotificationService.familyDevices joins family_devices on tenant_id, access_code_id). There was no index for it, so
-- each mark read every family phone on the platform. With 200 teachers of 1,000 students (260,000 phones) one mark took
-- 39 ms of database time and the whole server stopped at 26 marks a second; with this index it is 4 ms and 228.
CREATE INDEX family_devices_access_code_idx ON family_devices (tenant_id, access_code_id);
