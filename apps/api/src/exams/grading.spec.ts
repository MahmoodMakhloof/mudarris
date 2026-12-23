import {
  AnswerIn,
  GradeEvent,
  GradedQuestion,
  Submission,
  competitionRanks,
  deriveResult,
  latestGrades,
  pickSubmission,
} from './grading';
import { StudentSet } from './question-set';

function permutations<T>(xs: T[]): T[][] {
  if (xs.length <= 1) return [xs.slice()];
  return xs.flatMap((x, i) => permutations([...xs.slice(0, i), ...xs.slice(i + 1)]).map((rest) => [x, ...rest]));
}

const uuid = (n: number): string => `00000000-0000-4000-8000-${n.toString(16).padStart(12, '0')}`;

function sub(id: string, p: Partial<Submission> = {}): Submission {
  return { id, source: 'online', attempt: 0, revision: 0, status: 'submitted', payloadHash: 'a'.repeat(64), answers: [], overrideScore: null, examStatusAtReceipt: 'running', ...p };
}

function ans(questionId: string, p: Partial<AnswerIn> = {}): AnswerIn {
  return { questionId, selectedOption: null, numericAnswer: null, numericMarkedCorrect: null, textAnswer: null, photoIds: [], answeredAt: null, ...p };
}

function q(id: string, p: Partial<GradedQuestion> = {}): GradedQuestion {
  return { id, type: 'mcq', isBonus: false, marks: '1.00', correctOptions: [0], acceptedAnswers: [], cancelled: false, ...p };
}

function grade(id: string, questionId: string, marks: string, ts: string, actorId = uuid(900)): GradeEvent {
  return { id, questionId, marks, feedback: null, actorId, effectiveTs: new Date(ts) };
}

function setOf(questionIds: string[], bonusIds: string[] = []): StudentSet {
  return { questionIds, bonusIds, optionOrder: {}, modelNumber: 100 };
}

const qmap = (...qs: GradedQuestion[]): Map<string, GradedQuestion> => new Map(qs.map((x) => [x.id, x]));

describe('pickSubmission (Review Focus 2)', () => {
  it('returns null for no submissions', () => {
    expect(pickSubmission([], 'running')).toBeNull();
  });

  it('S3, S3′ (same hash) and a stale S2 in_progress → S3 in all 6 permutations', () => {
    const S3 = sub(uuid(1), { revision: 3, payloadHash: 'c'.repeat(64) });
    const S3b = sub(uuid(2), { revision: 3, payloadHash: 'c'.repeat(64) });
    const S2 = sub(uuid(3), { revision: 2, status: 'in_progress', payloadHash: 'f'.repeat(64) });
    const perms = permutations([S3, S3b, S2]);
    expect(perms).toHaveLength(6);
    for (const order of perms) expect(pickSubmission(order, 'running')).toBe(S3);
  });

  it('two divergent rev-3 payloads → the larger hash wins in either order', () => {
    const A = sub(uuid(1), { revision: 3, payloadHash: 'aa'.padEnd(64, '0') });
    const B = sub(uuid(2), { revision: 3, payloadHash: 'bb'.padEnd(64, '0') });
    expect(pickSubmission([A, B], 'running')).toBe(B);
    expect(pickSubmission([B, A], 'running')).toBe(B);
  });

  it('attempt 1 rev 0 beats attempt 0 rev 9', () => {
    const A0 = sub(uuid(1), { attempt: 0, revision: 9, payloadHash: 'f'.repeat(64) });
    const A1 = sub(uuid(2), { attempt: 1, revision: 0, payloadHash: '0'.repeat(64) });
    expect(pickSubmission([A0, A1], 'running')).toBe(A1);
    expect(pickSubmission([A1, A0], 'running')).toBe(A1);
  });

  it('an online submission beats a paper one', () => {
    const P = sub(uuid(1), { source: 'paper', attempt: 5, revision: 5, payloadHash: 'f'.repeat(64) });
    const O = sub(uuid(2), { source: 'online' });
    expect(pickSubmission([P, O], 'running')).toBe(O);
    expect(pickSubmission([O, P], 'running')).toBe(O);
  });

  it('R12: a submission received while the exam was draft counts only while the exam is still draft', () => {
    const test = sub(uuid(1), { revision: 9, payloadHash: 'f'.repeat(64), examStatusAtReceipt: 'draft' });
    const real = sub(uuid(2), { revision: 1, payloadHash: '0'.repeat(64), examStatusAtReceipt: 'running' });
    for (const exam of ['ready', 'running', 'paused', 'finished', 'deleted']) {
      expect(pickSubmission([test, real], exam)).toBe(real);
      expect(pickSubmission([real, test], exam)).toBe(real);
      expect(pickSubmission([test], exam)).toBeNull();
    }
    expect(pickSubmission([test, real], 'draft')).toBe(test);
  });
});

describe('latestGrades (Review Focus 1)', () => {
  const Q7 = uuid(7);
  const A = grade(uuid(11), Q7, '5.00', '2026-12-01T10:00:00Z', uuid(901));
  const B = grade(uuid(10), Q7, '7.00', '2026-12-01T10:05:00Z', uuid(902));

  it('the later effective ts wins in both orders', () => {
    expect(latestGrades([A, B]).get(Q7)).toBe(B);
    expect(latestGrades([B, A]).get(Q7)).toBe(B);
  });

  it('equal ts → the larger event id wins', () => {
    const X = grade(uuid(20), Q7, '1.00', '2026-12-01T10:00:00Z');
    const Y = grade(uuid(21), Q7, '2.00', '2026-12-01T10:00:00Z');
    for (const order of permutations([X, Y])) expect(latestGrades(order).get(Q7)).toBe(Y);
  });

  it('keeps one grade per question', () => {
    const other = grade(uuid(30), uuid(8), '3.00', '2026-12-01T09:00:00Z');
    const m = latestGrades([A, other, B]);
    expect([...m.keys()].sort()).toEqual([Q7, uuid(8)].sort());
    expect(m.get(uuid(8))).toBe(other);
  });

  it('deriveResult with that grade on a 10-mark essay + 8 one-mark MCQs → 15.00 / 83.33 in either arrival order', () => {
    const mcqs = Array.from({ length: 8 }, (_, i) => q(uuid(100 + i)));
    const essay = q(Q7, { type: 'essay', marks: '10.00', correctOptions: [] });
    const questions = qmap(...mcqs, essay);
    const set = setOf([...mcqs.map((m) => m.id), Q7]);
    const s = sub(uuid(50), { answers: [...mcqs.map((m) => ans(m.id, { selectedOption: 0 })), ans(Q7, { textAnswer: 'essay' })] });
    const results = permutations([A, B]).map((order) => deriveResult(set, questions, s, latestGrades(order), '0.00'));
    expect(results[1]).toEqual(results[0]);
    const d = results[0];
    expect(d).toMatchObject({ totalMarks: '18.00', autoScore: '8.00', essayScore: '7.00', score: '15.00', effectiveScore: '15.00', percentage: '83.33', essaysTotal: 1, essaysGraded: 1 });
    const essayOut = d.answers.find((a) => a.questionId === Q7);
    expect(essayOut).toMatchObject({ awardedMarks: '7.00', gradedBy: uuid(902), gradedAt: '2026-12-01T10:05:00.000Z', isCorrect: false });
  });
});

describe('deriveResult scoring', () => {
  it('an MCQ with correctOptions [1,3]: 3 → correct, 2 → wrong', () => {
    const Q = q(uuid(1), { correctOptions: [1, 3] });
    const set = setOf([Q.id]);
    const right = deriveResult(set, qmap(Q), sub(uuid(9), { answers: [ans(Q.id, { selectedOption: 3 })] }), new Map(), '0.00');
    expect(right).toMatchObject({ score: '1.00', percentage: '100.00' });
    expect(right.answers[0]).toMatchObject({ isCorrect: true, awardedMarks: '1.00' });
    const wrong = deriveResult(set, qmap(Q), sub(uuid(9), { answers: [ans(Q.id, { selectedOption: 2 })] }), new Map(), '0.00');
    expect(wrong).toMatchObject({ score: '0.00', percentage: '0.00' });
    expect(wrong.answers[0]).toMatchObject({ isCorrect: false, awardedMarks: '0.00' });
  });

  it('a cancelled question → full marks for a blank answer', () => {
    const Q = q(uuid(1), { cancelled: true, marks: '2.00' });
    const Q2 = q(uuid(2), { marks: '2.00' });
    const d = deriveResult(setOf([Q.id, Q2.id]), qmap(Q, Q2), sub(uuid(9)), new Map(), '0.00');
    expect(d).toMatchObject({ totalMarks: '4.00', autoScore: '2.00', score: '2.00', percentage: '50.00' });
  });

  it('numeric "٠٫٥" against ["1/2"] → correct; numericMarkedCorrect false overrides a match', () => {
    const Q = q(uuid(1), { type: 'numeric', correctOptions: [], acceptedAnswers: ['1/2'] });
    const ok = deriveResult(setOf([Q.id]), qmap(Q), sub(uuid(9), { answers: [ans(Q.id, { numericAnswer: '٠٫٥' })] }), new Map(), '0.00');
    expect(ok.score).toBe('1.00');
    expect(ok.answers[0].isCorrect).toBe(true);
    const over = deriveResult(setOf([Q.id]), qmap(Q), sub(uuid(9), { answers: [ans(Q.id, { numericAnswer: '0.5', numericMarkedCorrect: false })] }), new Map(), '0.00');
    expect(over.score).toBe('0.00');
    const forced = deriveResult(setOf([Q.id]), qmap(Q), sub(uuid(9), { answers: [ans(Q.id, { numericAnswer: '7', numericMarkedCorrect: true })] }), new Map(), '0.00');
    expect(forced.score).toBe('1.00');
  });

  it('manual bonus 3.00 on 8.00 of 10 → effective 10.00 (capped), bonus 3.00, 100.00', () => {
    const qs = Array.from({ length: 10 }, (_, i) => q(uuid(100 + i)));
    const answers = qs.map((x, i) => ans(x.id, { selectedOption: i < 8 ? 0 : 1 }));
    const d = deriveResult(setOf(qs.map((x) => x.id)), qmap(...qs), sub(uuid(9), { answers }), new Map(), '3.00');
    expect(d).toMatchObject({ score: '8.00', bonusEarned: '0.00', bonus: '3.00', effectiveScore: '10.00', totalMarks: '10.00', percentage: '100.00' });
  });

  it('bonus questions add to bonusEarned, not to totalMarks', () => {
    const Q = q(uuid(1), { marks: '4.00' });
    const B = q(uuid(2), { isBonus: true, marks: '1.00' });
    const d = deriveResult(setOf([Q.id], [B.id]), qmap(Q, B), sub(uuid(9), { answers: [ans(B.id, { selectedOption: 0 })] }), new Map(), '0.50');
    expect(d).toMatchObject({ totalMarks: '4.00', score: '0.00', bonusEarned: '1.00', bonus: '1.50', effectiveScore: '1.50', percentage: '37.50' });
  });

  it('overrideScore 6.50 → score 6.50', () => {
    const qs = Array.from({ length: 10 }, (_, i) => q(uuid(100 + i)));
    const d = deriveResult(setOf(qs.map((x) => x.id)), qmap(...qs), sub(uuid(9), { source: 'paper', overrideScore: '6.50' }), new Map(), '0.00');
    expect(d).toMatchObject({ score: '6.50', effectiveScore: '6.50', percentage: '65.00' });
  });

it('a paper exam without questions is marked out of its typed total', () => {
    const typed = (overrideScore: string | null, over = {}) => deriveResult(setOf([]), qmap(), sub(uuid(9), { source: 'paper', overrideScore, ...over }), new Map(), '0.00', '20.00');
    expect(typed('17.50')).toMatchObject({ totalMarks: '20.00', score: '17.50', effectiveScore: '17.50', percentage: '87.50', essaysTotal: 0 });
    expect(typed(null)).toMatchObject({ totalMarks: '20.00', score: '0.00', percentage: '0.00' });
    // An online submission is never marked out of it, and questions always count for themselves.
    expect(typed(null, { source: 'online' })).toMatchObject({ totalMarks: '0.00' });
    const Q = q(uuid(1), { type: 'mcq', marks: '5.00', correctOptions: [1] });
    expect(deriveResult(setOf([Q.id]), qmap(Q), sub(uuid(9), { source: 'paper', overrideScore: '4.00' }), new Map(), '0.00', '20.00')).toMatchObject({ totalMarks: '5.00', percentage: '80.00' });
  });

  it('answers to an unknown question id → unknownAnswerIds, excluded from the score', () => {
    const Q = q(uuid(1));
    const stray = uuid(77);
    const d = deriveResult(setOf([Q.id]), qmap(Q, q(stray)), sub(uuid(9), { answers: [ans(stray, { selectedOption: 0 }), ans(Q.id, { selectedOption: 1 })] }), new Map(), '0.00');
    expect(d.unknownAnswerIds).toEqual([stray]);
    expect(d).toMatchObject({ score: '0.00', autoScore: '0.00', totalMarks: '1.00' });
    expect(d.answers.find((a) => a.questionId === stray)).toMatchObject({ awardedMarks: null, isCorrect: null });
  });

  it('counts essays (incl. bonus essays) and graded essays; ignores grades for non-essays', () => {
    const E1 = q(uuid(1), { type: 'essay', marks: '5.00', correctOptions: [] });
    const E2 = q(uuid(2), { type: 'essay', marks: '5.00', correctOptions: [] });
    const EB = q(uuid(3), { type: 'essay', isBonus: true, marks: '2.00', correctOptions: [] });
    const M = q(uuid(4));
    const grades = latestGrades([grade(uuid(10), E1.id, '4.00', '2026-12-01T10:00:00Z'), grade(uuid(11), EB.id, '2.00', '2026-12-01T10:00:00Z'), grade(uuid(12), M.id, '1.00', '2026-12-01T10:00:00Z')]);
    const d = deriveResult(setOf([M.id, E1.id, E2.id], [EB.id]), qmap(E1, E2, EB, M), sub(uuid(9)), grades, '0.00');
    expect(d).toMatchObject({ totalMarks: '11.00', autoScore: '0.00', essayScore: '4.00', bonusEarned: '2.00', effectiveScore: '6.00', essaysTotal: 3, essaysGraded: 2 });
  });

  it('a cancelled essay counts in neither essaysTotal nor essaysGraded (graded or not), but still earns full marks', () => {
    const E = q(uuid(1), { type: 'essay', marks: '5.00', correctOptions: [] });
    const C = q(uuid(2), { type: 'essay', marks: '3.00', correctOptions: [], cancelled: true });
    const graded = latestGrades([grade(uuid(10), E.id, '4.00', '2026-12-01T10:00:00Z')]);
    const d = deriveResult(setOf([E.id, C.id]), qmap(E, C), sub(uuid(9)), graded, '0.00');
    expect(d).toMatchObject({ essaysTotal: 1, essaysGraded: 1, essayScore: '7.00', totalMarks: '8.00' });
    const both = latestGrades([grade(uuid(10), E.id, '4.00', '2026-12-01T10:00:00Z'), grade(uuid(11), C.id, '1.00', '2026-12-01T10:00:00Z')]);
    expect(deriveResult(setOf([E.id, C.id]), qmap(E, C), sub(uuid(9)), both, '0.00')).toMatchObject({ essaysTotal: 1, essaysGraded: 1, essayScore: '7.00' });
  });

  it('caps an essay grade at the question marks on read (e.g. after a marks reduction)', () => {
    const E = q(uuid(1), { type: 'essay', marks: '6.00', correctOptions: [] });
    const g = latestGrades([grade(uuid(10), E.id, '9.00', '2026-12-01T10:00:00Z')]);
    const d = deriveResult(setOf([E.id]), qmap(E), sub(uuid(9), { answers: [ans(E.id, { textAnswer: 'x' })] }), g, '0.00');
    expect(d).toMatchObject({ essayScore: '6.00', score: '6.00', percentage: '100.00' });
    expect(d.answers[0]).toMatchObject({ awardedMarks: '6.00', isCorrect: true });
  });

  it('throws when a set question is missing from the question map', () => {
    expect(() => deriveResult(setOf([uuid(1)]), new Map(), sub(uuid(9)), new Map(), '0.00')).toThrow();
  });
});

describe('competitionRanks', () => {
  it('90, 80, 80, 70 + non-rankable 95 → 1, 2, 2, 4, null (any input order)', () => {
    const rows = [
      { id: 'a', percentage: '90.00', rankable: true },
      { id: 'b', percentage: '80.00', rankable: true },
      { id: 'c', percentage: '80.00', rankable: true },
      { id: 'd', percentage: '70.00', rankable: true },
      { id: 'e', percentage: '95.00', rankable: false },
    ];
    for (const order of permutations(rows)) {
      const r = competitionRanks(order);
      expect(Object.fromEntries(r)).toEqual({ a: 1, b: 2, c: 2, d: 4, e: null });
    }
  });

  it('100.00 vs 99.99 and 9.50 vs 10.00 compare numerically', () => {
    const r = competitionRanks([
      { id: 'x', percentage: '9.50', rankable: true },
      { id: 'y', percentage: '10.00', rankable: true },
      { id: 'z', percentage: '100.00', rankable: true },
    ]);
    expect(Object.fromEntries(r)).toEqual({ z: 1, y: 2, x: 3 });
  });
});
