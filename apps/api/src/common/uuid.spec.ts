import { HttpException } from '@nestjs/common';
import { isUuid, ParseUuidOr404Pipe } from './uuid';

describe('uuid helpers', () => {
  const id = '018f0000-0000-7000-8000-000000000000';

  it('isUuid accepts uuids only', () => {
    expect(isUuid(id)).toBe(true);
    expect(isUuid(id.toUpperCase())).toBe(true);
    for (const v of ['', 'not-a-uuid', `${id}x`, 42, undefined]) expect(isUuid(v)).toBe(false);
  });

  it('ParseUuidOr404Pipe passes uuids through and turns anything else into 404 not_found', () => {
    const pipe = new ParseUuidOr404Pipe('Student');
    expect(pipe.transform(id)).toBe(id);
    try {
      pipe.transform("1' or 1=1");
      throw new Error('expected a 404');
    } catch (e) {
      expect(e).toBeInstanceOf(HttpException);
      expect((e as HttpException).getStatus()).toBe(404);
      expect((e as HttpException).getResponse()).toEqual({ code: 'not_found', message: 'Student not found' });
    }
  });
});
