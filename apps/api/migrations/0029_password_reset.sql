-- Phase 2d: staff password reset by email.
--
-- Global like refresh_tokens: staff_users has no tenant, so there is no tenant_id and no RLS.
-- Only sha256(token) is stored; the token itself exists only in the emailed link fragment.
-- A row is single use: confirm flips used_at from NULL (atomically, with the expiry check). A new
-- request, a confirm and a password change void every other unused row of the user the same way.
-- Expired rows are removed by the retention job (0030).
CREATE TABLE password_reset_tokens (
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES staff_users(id),
  token_hash bytea NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  used_at timestamptz
);
CREATE INDEX password_reset_tokens_user_idx ON password_reset_tokens (user_id) WHERE used_at IS NULL;
GRANT SELECT, INSERT, UPDATE, DELETE ON password_reset_tokens TO mudarris_app;
