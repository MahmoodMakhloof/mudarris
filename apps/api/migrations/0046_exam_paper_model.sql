-- A paper exam whose order is shuffled is printed in a few models (أ, ب, ج, د) and photocopied. Which one a student had on
-- the desk decides what "question 7" was, so it is kept with the result.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION '0046 must be run by the migrating owner role, not mudarris_app';
  END IF;
END
$$;

ALTER TABLE exam_results ADD COLUMN paper_model smallint CHECK (paper_model BETWEEN 1 AND 26);
