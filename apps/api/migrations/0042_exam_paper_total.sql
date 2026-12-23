-- A paper exam without questions: the teacher corrected the papers by hand and only records each student's mark out of this
-- total. Null for an online exam, and for a paper exam built from the question bank, whose total is that of its questions.
ALTER TABLE exams
  ADD COLUMN paper_total numeric(7,2) CHECK (paper_total > 0),
  ADD CONSTRAINT exams_paper_total_kind CHECK (paper_total IS NULL OR kind = 'paper');
