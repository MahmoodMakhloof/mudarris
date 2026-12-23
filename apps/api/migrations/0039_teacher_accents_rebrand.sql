-- The December 2026 rebrand: teacher accents take new names and colours (packages/tokens teacherAccents).
-- Each stored accent moves to the nearest new one. One pass per tenant, so row security and the change feed see
-- every row (as in 0009). Group colours are free #RRGGBB values: the apps map them, so they stay as they are.
ALTER TABLE teacher_profiles DROP CONSTRAINT teacher_profiles_accent_check;
ALTER TABLE teacher_profiles ALTER COLUMN accent SET DEFAULT 'green';
DO $$
DECLARE t record;
BEGIN
  FOR t IN SELECT id FROM tenants LOOP
    PERFORM set_config('app.tenant_id', t.id::text, true);
    UPDATE teacher_profiles SET accent = CASE accent
      WHEN 'sapphire' THEN 'blue'
      WHEN 'ruby' THEN 'pink'
      WHEN 'amethyst' THEN 'violet'
      WHEN 'teal' THEN 'cyan'
      WHEN 'copper' THEN 'orange'
      WHEN 'graphite' THEN 'slate'
      ELSE 'green' END
    WHERE tenant_id = t.id;
  END LOOP;
  PERFORM set_config('app.tenant_id', '', true);
END $$;
ALTER TABLE teacher_profiles ADD CONSTRAINT teacher_profiles_accent_check
  CHECK (accent IN ('green','blue','cyan','violet','pink','orange','brown','navy','slate'));
