-- How whoever is stuck reaches the people who run the platform: mudarris.online/contact, which both apps open from their
-- settings. The number and the mail are the owner's to change (/admin/contact), so no app has them inside.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION '0045 must be run by the migrating owner role, not mudarris_app';
  END IF;
END
$$;

CREATE TABLE contact_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  -- As wa.me takes it: the country code, then the number, digits only. Null: there is only the mail.
  whatsapp text CHECK (whatsapp ~ '^[1-9][0-9]{7,14}$'),
  email text NOT NULL CHECK (char_length(email) BETWEEN 3 AND 254),
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO contact_settings (email) VALUES ('hello@mudarris.online');

ALTER TABLE contact_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE contact_settings FORCE ROW LEVEL SECURITY;
CREATE POLICY contact_read ON contact_settings FOR SELECT USING (true);
CREATE POLICY contact_platform_update ON contact_settings FOR UPDATE
  USING (current_setting('app.platform', true) = 'on') WITH CHECK (current_setting('app.platform', true) = 'on');
GRANT SELECT, UPDATE ON contact_settings TO mudarris_app;
