import { newFamilyCode, newReferralCode } from './referral-code';

describe('referral codes', () => {
  it('teacher code is T- plus 4 Crockford chars (no I, L, O, U)', () => {
    for (let i = 0; i < 200; i++) expect(newReferralCode()).toMatch(/^T-[0-9A-HJKMNP-TV-Z]{4}$/);
  });
  it('family code is fam_ plus 6 Crockford chars', () => {
    for (let i = 0; i < 200; i++) expect(newFamilyCode()).toMatch(/^fam_[0-9A-HJKMNP-TV-Z]{6}$/);
  });
});
