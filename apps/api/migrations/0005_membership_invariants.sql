-- v1 invariant: a staff user belongs to exactly one tenant. Auth resolves "the"
-- membership by user id (auth_membership_for_user), so a second membership would
-- make the role/permissions it returns ambiguous across tenants.
ALTER TABLE memberships ADD CONSTRAINT memberships_user_id_key UNIQUE (user_id);
ALTER TABLE memberships ADD CONSTRAINT memberships_status_check CHECK (status IN ('active', 'disabled'));
