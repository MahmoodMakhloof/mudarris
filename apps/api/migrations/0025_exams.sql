-- Phase 2c: exams (synced) and their frozen question snapshots (NOT synced).
--
-- exam_questions holds the question content and answer keys copied from the bank at
-- exam.set_questions time. It is deliberately outside the change feed: devices fetch it only
-- as a signed, content-addressed JSON file (GET /exams/:id/questions-url, essays-url).
-- exams.questions_hash / essays_hash name those files; the feed carries the hashes only.

CREATE TABLE exams (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  group_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('online', 'paper')),
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
  subject text NOT NULL,
  term text CHECK (term IN ('term1', 'term2')),
  exam_date date NOT NULL,
  duration_minutes int NOT NULL CHECK (duration_minutes BETWEEN 1 AND 600),
  -- settings
  shuffle_questions boolean NOT NULL DEFAULT false,
  shuffle_options boolean NOT NULL DEFAULT false,
  allow_back boolean NOT NULL DEFAULT true,
  questions_per_student int CHECK (questions_per_student > 0),
  essays_per_student int CHECK (essays_per_student >= 0),
  participant_student_ids jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(participant_student_ids) = 'array'),
  smart_students jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(smart_students) = 'array'),
  bonus_student_ids jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(bonus_student_ids) = 'array'),
  show_wrong_answers_student_ids jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(show_wrong_answers_student_ids) = 'array'),
  essay_graders jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(essay_graders) = 'array'),
  -- lifecycle
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'ready', 'running', 'paused', 'finished', 'deleted')),
  -- question summary (a cache written by exam.set_questions / exam.regrade)
  questions_hash text CHECK (questions_hash ~ '^[0-9a-f]{64}$'),
  essays_hash text CHECK (essays_hash ~ '^[0-9a-f]{64}$'),
  question_count int NOT NULL DEFAULT 0 CHECK (question_count >= 0),
  essay_count int NOT NULL DEFAULT 0 CHECK (essay_count >= 0),
  bonus_count int NOT NULL DEFAULT 0 CHECK (bonus_count >= 0),
  marks_pool numeric(7,2) NOT NULL DEFAULT 0 CHECK (marks_pool >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, group_id) REFERENCES groups (tenant_id, id)
);
CREATE INDEX exams_group ON exams (tenant_id, group_id);
SELECT public.enable_tenant_rls('exams');
SELECT public.enable_change_feed('exams');
GRANT SELECT, INSERT, UPDATE ON exams TO mudarris_app;

CREATE TABLE exam_questions (
  id uuid PRIMARY KEY, -- examQuestionId(examId, bankQuestionId)
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  exam_id uuid NOT NULL,
  bank_question_id uuid, -- provenance only: no FK, the snapshot outlives bank edits and deletes
  position int NOT NULL CHECK (position >= 0),
  type text NOT NULL CHECK (type IN ('mcq', 'numeric', 'essay')),
  is_bonus boolean NOT NULL DEFAULT false,
  marks numeric(7,2) NOT NULL CHECK (marks > 0),
  difficulty text CHECK (difficulty IN ('easy', 'medium', 'hard')),
  content jsonb NOT NULL CHECK (jsonb_typeof(content) = 'object'),
  correct_options jsonb CHECK (correct_options IS NULL OR jsonb_typeof(correct_options) = 'array'),
  accepted_answers jsonb CHECK (accepted_answers IS NULL OR jsonb_typeof(accepted_answers) = 'array'),
  cancelled boolean NOT NULL DEFAULT false,
  UNIQUE (tenant_id, exam_id, position),
  FOREIGN KEY (tenant_id, exam_id) REFERENCES exams (tenant_id, id)
);
SELECT public.enable_tenant_rls('exam_questions');
-- No enable_change_feed: see the header. Listed in NOT_SYNCED (test/db/migrate.e2e-spec.ts).
GRANT SELECT, INSERT, UPDATE, DELETE ON exam_questions TO mudarris_app;
