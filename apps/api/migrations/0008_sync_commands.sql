-- Idempotency log for POST /sync/commands: one row per applied or rejected command.
-- `retry` outcomes are never stored. Not synced (no change feed) and append-only for the app.
CREATE TABLE sync_commands (
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  command_id uuid NOT NULL,
  type text NOT NULL,
  -- sha256 of the canonical JSON of {type, payload} (keys sorted, recursive).
  payload_hash bytea NOT NULL,
  actor_id uuid NOT NULL,
  client_ts timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  status text NOT NULL CHECK (status IN ('applied', 'rejected')),
  result jsonb NOT NULL,
  PRIMARY KEY (tenant_id, command_id)
);
SELECT public.enable_tenant_rls('sync_commands');

GRANT SELECT, INSERT ON sync_commands TO mudarris_app;
