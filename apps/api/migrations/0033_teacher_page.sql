-- Phase 5 (web), Task 1: slug history for teacher pages at mudarris.online/<slug>.
--
-- When a tenant renames its slug, the old one is recorded here and held for 90 days
-- (SLUG_HOLD_DAYS in profile.service.ts): another tenant cannot claim it during the hold, the
-- same tenant can reclaim it at any time, and an expired row is deleted when the slug is claimed.
-- The public page (Task 3) uses it to redirect an old slug to the current one.
--
-- Global like tenants: the old-slug lookup is deliberately cross-tenant and unauthenticated, so
-- there is no RLS. The owner column is named owner_tenant_id (not tenant_id) so the catalog
-- rules for tenant tables (RLS + FORCE, change feed) do not apply (preflight C3).
-- The app role has no UPDATE: a re-hold of the same old slug is a DELETE then INSERT.
CREATE TABLE tenant_slug_history (
  old_slug citext PRIMARY KEY,
  owner_tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX tenant_slug_history_owner_idx ON tenant_slug_history (owner_tenant_id);
GRANT SELECT, INSERT, DELETE ON tenant_slug_history TO mudarris_app;
