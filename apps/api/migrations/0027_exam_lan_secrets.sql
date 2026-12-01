-- Phase 2c: per-tenant HMAC secret for LAN exams (NOT synced).
--
-- The teacher's LAN exam server proves to student devices that it belongs to the tenant with
-- hex(HMAC-SHA256(secret, "mudarris-exam|v<version>|<nonce>")) (src/exams/lan-proof.ts). The API
-- never verifies proofs; it only hands the secret to run_exams staff (GET /exams/lan-secret).
--
-- secret_enc = base64(AES-256-GCM(iv || tag || ciphertext)) of the base64url secret under CODE_ENC_KEY.
-- Exactly one current (retired_at IS NULL) version per tenant; a rotated-out version stays valid for
-- 24 h after retired_at (LAN_SECRET_GRACE_MS). Rows are never deleted.
CREATE TABLE exam_lan_secrets (
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  version int NOT NULL CHECK (version >= 1),
  secret_enc text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  PRIMARY KEY (tenant_id, version)
);
CREATE UNIQUE INDEX exam_lan_secrets_one_current ON exam_lan_secrets (tenant_id) WHERE retired_at IS NULL;
SELECT public.enable_tenant_rls('exam_lan_secrets');
GRANT SELECT, INSERT, UPDATE ON exam_lan_secrets TO mudarris_app;
