-- Phase 2c: exam results (synced) over two append-only ledgers (NOT synced).
--
-- exam_results is a derived cache: ExamResults.recompute re-derives every grade column from
-- the result's submissions (pickSubmission), the exam's frozen exam_questions snapshot, the
-- essay grade events and manual_bonus (src/exams/grading.ts). An unchanged derivation writes
-- identical values, so the feed trigger records nothing.
--
-- exam_result_submissions and essay_grade_events are append-only (SELECT, INSERT only; a
-- catalog test asserts UPDATE/DELETE fail with 42501). Their ids are the commandId that
-- created them. Neither is in the change feed: the result row carries the winner.

CREATE TABLE exam_results (
  id uuid PRIMARY KEY, -- examResultId(examId, studentId)
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  exam_id uuid NOT NULL,
  student_id uuid NOT NULL,
  -- the winning submission
  source text CHECK (source IN ('online', 'paper')),
  attempt int CHECK (attempt >= 0),
  revision int CHECK (revision >= 0),
  status text CHECK (status IN ('in_progress', 'submitted', 'timed_out', 'blocked')),
  winning_submission_id uuid,
  answers jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(answers) = 'array'),
  unknown_answer_ids jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(unknown_answer_ids) = 'array'),
  started_at timestamptz,
  submitted_at timestamptz,
  time_taken_seconds int CHECK (time_taken_seconds >= 0),
  -- integrity
  blocked_reason text,
  tab_switches jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(tab_switches) = 'array'),
  tab_switch_count int NOT NULL DEFAULT 0 CHECK (tab_switch_count >= 0),
  off_roster boolean NOT NULL DEFAULT false,
  -- marks (numeric(7,2) marks, numeric(5,2) percentage)
  total_marks numeric(7,2) NOT NULL DEFAULT 0 CHECK (total_marks >= 0),
  auto_score numeric(7,2) NOT NULL DEFAULT 0 CHECK (auto_score >= 0),
  essay_score numeric(7,2) NOT NULL DEFAULT 0 CHECK (essay_score >= 0),
  score numeric(7,2) NOT NULL DEFAULT 0 CHECK (score >= 0),
  bonus_earned numeric(7,2) NOT NULL DEFAULT 0 CHECK (bonus_earned >= 0),
  manual_bonus numeric(7,2) NOT NULL DEFAULT 0,
  bonus numeric(7,2) NOT NULL DEFAULT 0,
  effective_score numeric(7,2) NOT NULL DEFAULT 0 CHECK (effective_score >= 0),
  percentage numeric(5,2) NOT NULL DEFAULT 0 CHECK (percentage BETWEEN 0 AND 100),
  rank int CHECK (rank >= 1),
  -- essays
  essay_state text NOT NULL DEFAULT 'none' CHECK (essay_state IN ('none', 'pending', 'approved')),
  essays_total int NOT NULL DEFAULT 0 CHECK (essays_total >= 0),
  essays_graded int NOT NULL DEFAULT 0 CHECK (essays_graded >= 0),
  -- approval
  approved_submission_id uuid,
  approved_by uuid REFERENCES staff_users(id),
  approved_at timestamptz,
  -- family visibility; family_visible_at = first time visible (the 2d notification hook point)
  family_visible boolean NOT NULL DEFAULT false,
  family_visible_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT exam_results_visible_has_time CHECK (NOT family_visible OR family_visible_at IS NOT NULL),
  UNIQUE (tenant_id, exam_id, student_id),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, exam_id) REFERENCES exams (tenant_id, id),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id)
);
CREATE INDEX exam_results_exam ON exam_results (tenant_id, exam_id);
CREATE INDEX exam_results_student ON exam_results (tenant_id, student_id); -- 2e family reads
SELECT public.enable_tenant_rls('exam_results');
SELECT public.enable_change_feed('exam_results');
GRANT SELECT, INSERT, UPDATE ON exam_results TO mudarris_app;

CREATE TABLE exam_result_submissions (
  id uuid PRIMARY KEY, -- the commandId that stored it
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  result_id uuid NOT NULL,
  source text NOT NULL CHECK (source IN ('online', 'paper')),
  attempt int NOT NULL CHECK (attempt >= 0),
  revision int NOT NULL CHECK (revision >= 0),
  status text NOT NULL CHECK (status IN ('in_progress', 'submitted', 'timed_out', 'blocked')),
  payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
  payload_hash text NOT NULL CHECK (payload_hash ~ '^[0-9a-f]{64}$'),
  client_ts timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL REFERENCES staff_users(id),
  -- The exam's status when this submission was stored (R12): a 'draft' submission (a teacher trying
  -- the exam on a real student's device) counts only while the exam is still draft.
  exam_status_at_receipt text NOT NULL
    CHECK (exam_status_at_receipt IN ('draft', 'ready', 'running', 'paused', 'finished', 'deleted')),
  -- An identical payload resent under another command id is stored once.
  UNIQUE (tenant_id, result_id, payload_hash),
  FOREIGN KEY (tenant_id, result_id) REFERENCES exam_results (tenant_id, id)
);
SELECT public.enable_tenant_rls('exam_result_submissions');
-- No enable_change_feed: listed in NOT_SYNCED (test/db/migrate.e2e-spec.ts). Append-only.
GRANT SELECT, INSERT ON exam_result_submissions TO mudarris_app;

CREATE TABLE essay_grade_events (
  id uuid PRIMARY KEY, -- the commandId that stored it
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  result_id uuid NOT NULL,
  question_id uuid NOT NULL,
  marks numeric(7,2) NOT NULL CHECK (marks >= 0),
  feedback text,
  client_ts timestamptz NOT NULL,
  -- least(clientTs, date_trunc('milliseconds', now()) + 5 min): the grade ordering time.
  effective_ts timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL REFERENCES staff_users(id),
  FOREIGN KEY (tenant_id, result_id) REFERENCES exam_results (tenant_id, id)
);
CREATE INDEX essay_grade_events_result ON essay_grade_events (tenant_id, result_id);
SELECT public.enable_tenant_rls('essay_grade_events');
-- No enable_change_feed: listed in NOT_SYNCED (test/db/migrate.e2e-spec.ts). Append-only.
GRANT SELECT, INSERT ON essay_grade_events TO mudarris_app;
