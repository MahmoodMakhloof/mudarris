-- The guardian's consent to a student's data being kept here. Egypt's data law (151 of 2020) treats a child's data as
-- sensitive and asks for the guardian's written consent.
--
-- The text belongs to the owner and his lawyer, so it lives in versions the admin panel adds (/admin/consent), and nobody
-- is asked anything until it is switched on there: version 1 below is a draft for the lawyer.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION '0043 must be run by the migrating owner role, not mudarris_app';
  END IF;
END
$$;

CREATE TABLE consent_texts (
  version int PRIMARY KEY CHECK (version > 0),
  body text NOT NULL CHECK (char_length(body) BETWEEN 80 AND 8000),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- One row: whether guardians are asked, what they read, and the oldest text whose consent still counts (a new text that
-- changes what is done with the data asks everybody again; a corrected word does not).
CREATE TABLE consent_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  asked boolean NOT NULL DEFAULT false,
  version int NOT NULL REFERENCES consent_texts(version),
  accepted_from int NOT NULL REFERENCES consent_texts(version),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (accepted_from <= version)
);

INSERT INTO consent_texts (version, body) VALUES (1,
'بصفتي ولي أمر الطالب، أوافق على أن يحتفظ المدرس ببيانات الطالب على منصة مدرِس ويستخدمها لمتابعته الدراسية فقط، وهي:
• الاسم والصف والمنطقة ورقم موبايل الطالب ورقم ولي الأمر.
• الحضور والواجبات ودرجات الامتحانات وإجاباته فيها، ومنها صور الحل.
• المصروفات والمدفوعات.

لا تُباع هذه البيانات ولا تُستخدم في الإعلانات. يطّلع عليها المدرس ومساعدوه وولي الأمر والطالب، وإدارة المنصة بالقدر اللازم لتشغيلها.

تبقى هذه البيانات محفوظة ما دام حساب المدرس موجودًا على المنصة. ويمكنني في أي وقت أن أطلب الاطلاع عليها أو تصحيحها أو مسحها، أو أن أسحب هذه الموافقة، من المدرس أو من إدارة المنصة.');
INSERT INTO consent_settings (version, accepted_from) VALUES (1, 1);

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['consent_texts','consent_settings'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY consent_read ON public.%I FOR SELECT USING (true)', t);
  END LOOP;
END
$$;
CREATE POLICY consent_platform_insert ON consent_texts FOR INSERT WITH CHECK (current_setting('app.platform', true) = 'on');
CREATE POLICY consent_platform_update ON consent_settings FOR UPDATE
  USING (current_setting('app.platform', true) = 'on') WITH CHECK (current_setting('app.platform', true) = 'on');
-- A text somebody agreed to is never edited or removed.
GRANT SELECT, INSERT ON consent_texts TO mudarris_app;
GRANT SELECT, UPDATE ON consent_settings TO mudarris_app;

-- The admin page shows who changed the text or the switch (audit rows without a tenant; see 0041).
CREATE POLICY audit_platform_consent ON audit_log FOR SELECT
  USING (tenant_id IS NULL AND entity = 'consent' AND current_setting('app.platform', true) = 'on');

-- Every yes and every withdrawal, as it was given: rows are only added. The latest one of a student is where he stands.
CREATE TABLE guardian_consents (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid NOT NULL,
  decision text NOT NULL CHECK (decision IN ('given','withdrawn')),
  source text NOT NULL CHECK (source IN ('registration','link','family_app','paper')),
  text_version int NOT NULL REFERENCES consent_texts(version),
  guardian_name text CHECK (char_length(guardian_name) BETWEEN 2 AND 80),
  recorded_by uuid REFERENCES staff_users(id),
  decided_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students(tenant_id, id),
  -- A signed paper is somebody's word: the staff member who holds it. The other ways are the guardian's own hand.
  CHECK ((source = 'paper') = (recorded_by IS NOT NULL)),
  CHECK (source = 'paper' OR decision = 'given')
);
CREATE INDEX guardian_consents_latest_idx ON guardian_consents (tenant_id, student_id, decided_at DESC, id DESC);
SELECT public.enable_tenant_rls('guardian_consents');
GRANT SELECT, INSERT ON guardian_consents TO mudarris_app;

-- A registration on the teacher's page carries the consent until it becomes a student.
ALTER TABLE pending_registrations
  ADD COLUMN guardian_name text CHECK (char_length(guardian_name) BETWEEN 2 AND 80),
  ADD COLUMN consent_version int REFERENCES consent_texts(version),
  ADD CONSTRAINT pending_registrations_consent_check CHECK (consent_version IS NULL OR guardian_name IS NOT NULL);
