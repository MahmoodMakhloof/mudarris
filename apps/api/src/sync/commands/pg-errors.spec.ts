import { mapPgError } from './pg-errors';

describe('mapPgError', () => {
  it('maps every class-22 data exception and not-null violations to validation_failed', () => {
    for (const code of ['22008', '22007', '22003', '22001', '22P02', '22023', '23502', '23514']) {
      expect(mapPgError({ code })?.code).toBe('validation_failed');
    }
  });
  it('keeps FK -> not_found and unique -> already_exists', () => {
    expect(mapPgError({ code: '23503' })?.code).toBe('not_found');
    expect(mapPgError({ code: '23505' })?.code).toBe('already_exists');
  });
  it('treats everything else (serialization, deadlock, connection) as transient', () => {
    for (const e of [{ code: '40001' }, { code: '40P01' }, { code: '08006' }, { code: 'ECONNRESET' }, { code: 22008 }, new Error('x'), null, 'x']) {
      expect(mapPgError(e)).toBeNull();
    }
  });
});
