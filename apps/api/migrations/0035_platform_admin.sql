-- Phase 5 (web), Task 6: platform admin accounts and their sessions.
--
-- Global (no tenant, no RLS): platform admins sit above every tenant and are never members of one.
-- A separate file from any later admin migration (preflight C7: an applied file is never edited).
--
-- platform_admins: argon2id password plus a TOTP second factor. totp_secret_enc is AES-256-GCM
-- (iv(12)|tag(16)|ciphertext) under HKDF-SHA256(CODE_ENC_KEY, info 'mudarris-admin-totp');
-- totp_last_step is the last 30 s step that logged in (replay protection: a login must use a
-- greater step, enforced by a conditional UPDATE). Admins are created by the create-admin CLI.
--
-- platform_admin_sessions: one row per login; only sha256(refresh token) is stored. Refresh rotates
-- token_hash in place and never extends absolute_expires_at (login + 12 h). Logout sets revoked_at.
-- The app role has no DELETE on either table: an admin is disabled (status), a session revoked.
CREATE TABLE platform_admins (
  id uuid PRIMARY KEY,
  email citext UNIQUE NOT NULL,
  password_hash text NOT NULL,
  totp_secret_enc bytea NOT NULL,
  totp_last_step bigint NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','disabled')),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE platform_admin_sessions (
  id uuid PRIMARY KEY,
  admin_id uuid NOT NULL REFERENCES platform_admins ON DELETE CASCADE,
  token_hash bytea UNIQUE NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  absolute_expires_at timestamptz NOT NULL,
  revoked_at timestamptz NULL
);
CREATE INDEX platform_admin_sessions_admin_idx ON platform_admin_sessions (admin_id);

GRANT SELECT, INSERT, UPDATE ON platform_admins TO mudarris_app;
GRANT SELECT, INSERT, UPDATE ON platform_admin_sessions TO mudarris_app;
