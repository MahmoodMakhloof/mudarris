-- Phase 5 (web), Task 6 follow-up (ruling P5-ADMIN-SESS): admin session hardening.
--
-- Separate file from 0035/0036 (preflight C7: an applied migration is never edited).
--
-- prev_token_hash: the refresh-token hash this session rotated out last. A refresh that presents it is a
-- replayed (stolen or stale) cookie: the API revokes the session and audits admin.token_reused.
-- Unique (random 32-byte tokens) and indexed for that lookup.
ALTER TABLE platform_admin_sessions ADD COLUMN prev_token_hash bytea NULL;
CREATE UNIQUE INDEX platform_admin_sessions_prev_token_hash_key
  ON platform_admin_sessions (prev_token_hash) WHERE prev_token_hash IS NOT NULL;

-- Least privilege: the app role may only UPDATE the columns the code writes. Disabling an admin, changing a
-- password or TOTP secret, and extending a session's absolute expiry are owner-only (psql / the CLI's INSERT).
REVOKE UPDATE ON platform_admins FROM mudarris_app;
GRANT UPDATE (totp_last_step) ON platform_admins TO mudarris_app;
REVOKE UPDATE ON platform_admin_sessions FROM mudarris_app;
GRANT UPDATE (token_hash, prev_token_hash, revoked_at) ON platform_admin_sessions TO mudarris_app;
