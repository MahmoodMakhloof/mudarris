-- By the class, most families do not pay at every class: they pay for 4, 8 or 12 at once, and the classes are taken from it (the credit
-- pays for them by itself). The group says how many the teacher collects each time, and whether a class the student missed is taken too.
ALTER TABLE groups
  ADD COLUMN sessions_per_payment smallint NOT NULL DEFAULT 1 CHECK (sessions_per_payment BETWEEN 1 AND 60),
  ADD COLUMN charge_absence boolean NOT NULL DEFAULT false;
