-- Phase 5 (web), Task 2: teacher page fields and media (logo, cover).
--
-- A separate file from 0033 (preflight C7): migrate.ts records applied files by name, so an
-- applied migration is never edited.
--
-- accent: one of the 8 teacher accents of packages/tokens/tokens.json (teacherAccents); the web
-- page applies it inside /<slug> only. page_show_schedule: show group times on the public page.
-- Media are content-addressed objects at t/<tenant>/brand/<kind>-<sha256> (TenantStorage.brandKey);
-- the row keeps the sha256 and the sniffed type, both set or both null.
ALTER TABLE teacher_profiles
  ADD COLUMN accent text NOT NULL DEFAULT 'champagne'
    CHECK (accent IN ('champagne','sapphire','emerald','ruby','amethyst','teal','copper','graphite')),
  ADD COLUMN page_show_schedule boolean NOT NULL DEFAULT true,
  ADD COLUMN logo_sha256 text NULL CHECK (logo_sha256 ~ '^[0-9a-f]{64}$'),
  ADD COLUMN logo_type text NULL CHECK (logo_type IN ('image/png','image/jpeg','image/webp')),
  ADD COLUMN cover_sha256 text NULL CHECK (cover_sha256 ~ '^[0-9a-f]{64}$'),
  ADD COLUMN cover_type text NULL CHECK (cover_type IN ('image/png','image/jpeg','image/webp')),
  ADD CONSTRAINT teacher_profiles_logo_pair CHECK ((logo_sha256 IS NULL) = (logo_type IS NULL)),
  ADD CONSTRAINT teacher_profiles_cover_pair CHECK ((cover_sha256 IS NULL) = (cover_type IS NULL));
