import { waNumber } from './wa-number';

describe('waNumber', () => {
  it('an Egyptian mobile, however it is written, gets its country code', () => {
    for (const v of ['01012345678', '010 1234 5678', '+201012345678', '0020 101 234 5678', '201012345678', '٠١٠١٢٣٤٥٦٧٨']) expect(waNumber(v)).toBe('201012345678');
  });

  it('a number from elsewhere needs its country code', () => {
    expect(waNumber('+966 50 123 4567')).toBe('966501234567');
    expect(waNumber('00966501234567')).toBe('966501234567');
    for (const v of ['0501234567', '966501234567', '0101234567', '+0101234567', 'hello', '']) expect(waNumber(v)).toBeNull();
  });
});
