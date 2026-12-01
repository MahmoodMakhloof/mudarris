import { v5 } from 'uuid';
import { EXAM_ID_NAMESPACE, examQuestionId, examResultId } from './exam-ids';

const V5 = /^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

describe('exam ids', () => {
  const e = '0192f3a4-0000-7000-8000-0000000000aa';
  const s = '0192f3a4-0000-7000-8000-0000000000bb';

  it('examResultId is a stable v5 uuid, case-insensitive, order-sensitive', () => {
    const a = examResultId(e, s);
    expect(a).toMatch(V5);
    expect(examResultId(e, s)).toBe(a);
    expect(examResultId(e.toUpperCase(), s.toUpperCase())).toBe(a);
    expect(examResultId(s, e)).not.toBe(a);
    expect(a).toBe(v5(`exam_result|${e}|${s}`, EXAM_ID_NAMESPACE));
  });

  it('examQuestionId is a stable v5 uuid distinct from the result id', () => {
    const q = examQuestionId(e, s);
    expect(q).toMatch(V5);
    expect(examQuestionId(e.toUpperCase(), s.toUpperCase())).toBe(q);
    expect(q).not.toBe(examResultId(e, s));
    expect(q).toBe(v5(`exam_question|${e}|${s}`, EXAM_ID_NAMESPACE));
  });
});
