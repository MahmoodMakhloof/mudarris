-- Platform admin list (Phase 6 Task 11): usage and last-activity columns read students, memberships and
-- sync_commands across tenants. Same app.platform bypass as 0031, SELECT only (permissive, OR-ed with the tenant
-- policy). The flag is only ever set by the server-side withPlatform() helper, never from request input.
CREATE POLICY platform_read ON students FOR SELECT USING (current_setting('app.platform', true) = 'on');
CREATE POLICY platform_read ON memberships FOR SELECT USING (current_setting('app.platform', true) = 'on');
CREATE POLICY platform_read ON sync_commands FOR SELECT USING (current_setting('app.platform', true) = 'on');
-- Cheap per-tenant max(received_at) for "last activity".
CREATE INDEX sync_commands_tenant_received_idx ON sync_commands (tenant_id, received_at DESC);
