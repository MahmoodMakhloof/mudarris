-- Phase 2c: the question bank (synced; staff with create_exams read it through the feed).
-- Soft-deleted via deleted_at (exam snapshots are unaffected); never hard-deleted by the app.
CREATE TABLE question_bank (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  subject text NOT NULL,
  stage text NOT NULL CHECK (stage IN ('primary', 'preparatory', 'secondary')),
  grade_year text CHECK (grade_year IN ('1st_primary','2nd_primary','3rd_primary','4th_primary','5th_primary','6th_primary','1st_preparatory','2nd_preparatory','3rd_preparatory','1st_secondary','2nd_secondary','3rd_secondary') AND grade_year LIKE '%\_' || stage),
  term text CHECK (term IN ('term1', 'term2')),
  lesson_id uuid,
  type text NOT NULL CHECK (type IN ('mcq', 'numeric', 'essay')),
  text text,
  text_ar text,
  image_id uuid,
  option_count smallint CHECK (option_count BETWEEN 2 AND 6),
  options jsonb CHECK (options IS NULL OR jsonb_typeof(options) = 'array'),
  options_ar jsonb CHECK (options_ar IS NULL OR jsonb_typeof(options_ar) = 'array'),
  options_in_image boolean NOT NULL DEFAULT false,
  correct_options jsonb CHECK (correct_options IS NULL OR jsonb_typeof(correct_options) = 'array'),
  accepted_answers jsonb CHECK (accepted_answers IS NULL OR jsonb_typeof(accepted_answers) = 'array'),
  explanation text,
  explanation_image_id uuid,
  difficulty text CHECK (difficulty IN ('easy', 'medium', 'hard')),
  tags jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(tags) = 'array'),
  default_marks numeric(7,2) NOT NULL DEFAULT 1 CHECK (default_marks > 0),
  times_used int NOT NULL DEFAULT 0 CHECK (times_used >= 0),
  deleted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  -- A lesson delete clears only lesson_id (column-list form, PG >= 15): tenant_id stays NOT NULL.
  FOREIGN KEY (tenant_id, lesson_id) REFERENCES lessons (tenant_id, id) ON DELETE SET NULL (lesson_id),
  CONSTRAINT question_bank_mcq_shape CHECK ((type = 'mcq') = (option_count IS NOT NULL AND correct_options IS NOT NULL)),
  CONSTRAINT question_bank_numeric_shape CHECK ((type = 'numeric') = (accepted_answers IS NOT NULL)),
  CONSTRAINT question_bank_has_content CHECK (coalesce(text, text_ar, image_id::text) IS NOT NULL)
);
CREATE INDEX question_bank_taxonomy ON question_bank (tenant_id, subject, stage, grade_year);
SELECT public.enable_tenant_rls('question_bank');
SELECT public.enable_change_feed('question_bank');
GRANT SELECT, INSERT, UPDATE ON question_bank TO mudarris_app;
