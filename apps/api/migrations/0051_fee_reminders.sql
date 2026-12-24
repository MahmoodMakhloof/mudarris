-- Whether parents are reminded of unpaid fees without the teacher sending anything (kind fees_due, in the parent's app only). Off until he
-- turns it on: asking a family for money is his to decide.
ALTER TABLE teacher_profiles ADD COLUMN fee_reminders boolean NOT NULL DEFAULT false;
