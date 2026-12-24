-- Where families send a teacher his money: a phone wallet (Vodafone Cash and the like) and InstaPay. No money goes through us; parents
-- read these beside what they owe and transfer by themselves. The API lets only the owner write them, because whoever changes them
-- changes whose pocket the fees go to.
ALTER TABLE teacher_profiles
  ADD COLUMN pay_wallet text CHECK (pay_wallet ~ '^01[0125][0-9]{8}$'),
  ADD COLUMN pay_instapay text CHECK (pay_instapay <> '' AND char_length(pay_instapay) <= 100);
