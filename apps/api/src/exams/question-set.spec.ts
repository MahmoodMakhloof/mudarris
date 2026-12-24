import { readFileSync } from 'fs';
import { join } from 'path';
import { paperModelSeed, sameQuestionsForAll, SetQuestion, SetSettings, StudentSet, studentQuestionSet } from './question-set';

const EXAM = '0192f3a4-0000-7000-8000-00000000e001';
const STUDENT = '0192f3a4-0000-7000-8000-000000005001';
const OTHER = '0192f3a4-0000-7000-8000-000000005002';

const qid = (n: number): string => `00000000-0000-4000-8000-${n.toString().padStart(12, '0')}`;

function q(n: number, over: Partial<SetQuestion> = {}): SetQuestion {
  return {
    id: qid(n),
    position: n,
    type: 'mcq',
    isBonus: false,
    difficulty: 'easy',
    optionCount: 4,
    optionsInImage: false,
    ...over,
  };
}

function settings(over: Partial<SetSettings> = {}): SetSettings {
  return {
    examId: EXAM,
    questionsPerStudent: null,
    essaysPerStudent: null,
    shuffleQuestions: false,
    shuffleOptions: false,
    smartStudents: [],
    bonusStudentIds: [],
    ...over,
  };
}

const range = (a: number, b: number): number[] => Array.from({ length: b - a + 1 }, (_, i) => a + i);
/** 10 questions, 1–4 hard. */
const pool10 = (): SetQuestion[] =>
  range(1, 10).map((n) => q(n, { difficulty: n <= 4 ? 'hard' : n % 2 ? 'medium' : 'easy' }));
const hardIn = (set: StudentSet, qs: SetQuestion[]): number =>
  set.questionIds.filter((id) => qs.find((x) => x.id === id)?.difficulty === 'hard').length;

describe('printed models', () => {
  it('are the order of a student who does not exist: the same everywhere, different from one another', () => {
    const file = JSON.parse(readFileSync(join(__dirname, 'question-set.vectors.json'), 'utf8')) as {
      paperModelSeeds: { examId: string; model: number; seed: string }[];
    };
    expect(file.paperModelSeeds.length).toBeGreaterThan(3);
    for (const v of file.paperModelSeeds) expect(paperModelSeed(v.examId, v.model)).toBe(v.seed);
    const qs = range(1, 12).map((n) => q(n));
    const s = settings({ shuffleQuestions: true });
    const orders = [1, 2, 3, 4].map((m) => studentQuestionSet(s, qs, paperModelSeed(EXAM, m), 0).questionIds);
    expect(new Set(orders.map((o) => o.join())).size).toBe(4);
    for (const o of orders) expect([...o].sort()).toEqual(qs.map((x) => x.id));
  });

  it('need every student to have the same questions', () => {
    const qs = [...range(1, 6).map((n) => q(n)), q(7, { type: 'essay' }), q(8, { type: 'essay' })];
    const same = (over: Partial<SetSettings>, list = qs) => sameQuestionsForAll(settings(over), list);
    expect(same({})).toBe(true);
    expect(same({ questionsPerStudent: 6, essaysPerStudent: 2 })).toBe(true);
    expect(same({ questionsPerStudent: 5 })).toBe(false);
    expect(same({ essaysPerStudent: 1 })).toBe(false);
    // Bonus questions for everybody change nothing; for a few students they do.
    const bonus = [...qs, q(9, { isBonus: true })];
    expect(same({}, bonus)).toBe(true);
    expect(same({ bonusStudentIds: [STUDENT] }, bonus)).toBe(false);
    expect(same({ bonusStudentIds: [STUDENT] })).toBe(true);
  });
});

describe('studentQuestionSet', () => {
  it('is deterministic and attempt-sensitive', () => {
    const qs = range(1, 20).map((n) => q(n));
    const s = settings({ questionsPerStudent: 5, shuffleQuestions: true, shuffleOptions: true });
    const a = studentQuestionSet(s, qs, STUDENT, 0);
    expect(studentQuestionSet(s, qs, STUDENT, 0)).toEqual(a);
    expect(a.questionIds).toHaveLength(5);
    expect(new Set(a.questionIds).size).toBe(5);
    const b = studentQuestionSet(s, qs, STUDENT, 1);
    expect(b.questionIds).toHaveLength(5);
    expect(b.questionIds).not.toEqual(a.questionIds);
    // modelNumber depends on exam + student only.
    expect(b.modelNumber).toBe(a.modelNumber);
    expect(a.modelNumber).toBeGreaterThanOrEqual(100);
    expect(a.modelNumber).toBeLessThanOrEqual(999);
  });

  describe('smart students (pool 10, 4 hard, n = 5)', () => {
    const qs = pool10();
    it('hardCount 3 → exactly 3 hard', () => {
      const s = settings({ questionsPerStudent: 5, smartStudents: [{ studentId: STUDENT, hardCount: 3 }] });
      const set = studentQuestionSet(s, qs, STUDENT, 0);
      expect(set.questionIds).toHaveLength(5);
      expect(hardIn(set, qs)).toBe(3);
    });
    it('hardCount null → floor(n/5) = 1 hard', () => {
      const s = settings({ questionsPerStudent: 5, smartStudents: [{ studentId: STUDENT, hardCount: null }] });
      expect(hardIn(studentQuestionSet(s, qs, STUDENT, 0), qs)).toBe(1);
    });
    it('non-smart student → 0 hard', () => {
      const s = settings({ questionsPerStudent: 5, smartStudents: [{ studentId: OTHER, hardCount: 4 }] });
      for (const attempt of [0, 1, 2, 3]) expect(hardIn(studentQuestionSet(s, qs, STUDENT, attempt), qs)).toBe(0);
    });
    it('tops up with hard questions when non-hard run out', () => {
      const few = range(1, 10).map((n) => q(n, { difficulty: n === 10 ? 'easy' : 'hard' }));
      const set = studentQuestionSet(settings({ questionsPerStudent: 5 }), few, STUDENT, 0);
      expect(set.questionIds).toHaveLength(5);
      expect(set.questionIds).toContain(qid(10));
      expect(hardIn(set, few)).toBe(4);
    });
  });

  it('n ≥ pool → every auto question for every student, by position', () => {
    const qs = pool10();
    for (const n of [null, 0, 10, 11]) {
      const s = settings({ questionsPerStudent: n, smartStudents: [{ studentId: STUDENT, hardCount: 3 }] });
      expect(studentQuestionSet(s, qs, STUDENT, 0).questionIds).toEqual(range(1, 10).map(qid));
      expect(studentQuestionSet(s, qs, OTHER, 2).questionIds).toEqual(range(1, 10).map(qid));
    }
  });

  it('orders by position then id when not shuffled', () => {
    const qs = [q(3, { position: 1 }), q(1, { position: 2 }), q(2, { position: 1 })];
    expect(studentQuestionSet(settings(), qs, STUDENT, 0).questionIds).toEqual([qid(2), qid(3), qid(1)]);
  });

  it('puts essays after auto questions and honours essaysPerStudent', () => {
    const qs = [
      q(1, { type: 'essay', optionCount: 0 }),
      q(2),
      q(3, { type: 'essay', optionCount: 0 }),
      q(4, { type: 'numeric', optionCount: 0 }),
      q(5, { type: 'essay', optionCount: 0 }),
    ];
    const essays = new Set([qid(1), qid(3), qid(5)]);
    for (const shuffleQuestions of [false, true]) {
      const all = studentQuestionSet(settings({ shuffleQuestions }), qs, STUDENT, 0).questionIds;
      expect(all).toHaveLength(5);
      expect(all.slice(0, 2).every((id) => !essays.has(id))).toBe(true);
      expect(all.slice(2).every((id) => essays.has(id))).toBe(true);
    }
    expect(studentQuestionSet(settings(), qs, STUDENT, 0).questionIds.slice(2)).toEqual([qid(1), qid(3), qid(5)]);
    const one = studentQuestionSet(settings({ essaysPerStudent: 1 }), qs, STUDENT, 0).questionIds;
    expect(one).toHaveLength(3);
    expect(essays.has(one[2])).toBe(true);
    expect(studentQuestionSet(settings({ essaysPerStudent: 0 }), qs, STUDENT, 0).questionIds).toEqual([qid(2), qid(4)]);
  });

  it('shuffles options only for mcq questions without image options', () => {
    const qs = [q(1, { optionCount: 5 }), q(2, { optionsInImage: true }), q(3, { type: 'numeric', optionCount: 0 })];
    const set = studentQuestionSet(settings({ shuffleOptions: true }), qs, STUDENT, 0);
    expect(Object.keys(set.optionOrder)).toEqual([qid(1)]);
    expect([...set.optionOrder[qid(1)]].sort()).toEqual([0, 1, 2, 3, 4]);
    expect(studentQuestionSet(settings(), qs, STUDENT, 0).optionOrder).toEqual({});
  });

  it('shows bonus questions only to listed students; an empty list means everyone', () => {
    const qs = [q(1), q(2, { isBonus: true }), q(3, { isBonus: true, position: 0 })];
    const all = studentQuestionSet(settings(), qs, STUDENT, 0);
    expect(all.questionIds).toEqual([qid(1)]);
    expect(all.bonusIds).toEqual([qid(3), qid(2)]);
    const s = settings({ bonusStudentIds: [OTHER] });
    expect(studentQuestionSet(s, qs, STUDENT, 0).bonusIds).toEqual([]);
    expect(studentQuestionSet(s, qs, OTHER, 0).bonusIds).toEqual([qid(3), qid(2)]);
  });

  it('lowercases every uuid input (R3): upper- and lowercase inputs give identical output', () => {
    const qs = [
      ...range(1, 12).map((n) => q(n, { difficulty: n % 3 ? 'easy' : 'hard', optionCount: 5 })),
      q(13, { type: 'essay', optionCount: 0 }),
      q(14, { type: 'essay', optionCount: 0 }),
      q(15, { isBonus: true }),
    ];
    const s = settings({
      questionsPerStudent: 6,
      essaysPerStudent: 1,
      shuffleQuestions: true,
      shuffleOptions: true,
      smartStudents: [{ studentId: STUDENT, hardCount: 2 }],
      bonusStudentIds: [STUDENT],
    });
    const lower = studentQuestionSet(s, qs, STUDENT, 1);
    const upQs = qs.map((x) => ({ ...x, id: x.id.toUpperCase() }));
    const upS = settings({
      ...s,
      examId: EXAM.toUpperCase(),
      smartStudents: [{ studentId: STUDENT.toUpperCase(), hardCount: 2 }],
      bonusStudentIds: [STUDENT.toUpperCase()],
    });
    for (const sid of [STUDENT, STUDENT.toUpperCase()]) {
      expect(studentQuestionSet(upS, upQs, sid, 1)).toEqual(lower);
      expect(studentQuestionSet(s, qs, sid, 1)).toEqual(lower);
    }
    expect(hardIn(lower, qs)).toBe(2);
    expect(lower.bonusIds).toEqual([qid(15)]);
  });

  describe('portable vectors (question-set.vectors.json, shared with the Dart client)', () => {
    interface VectorCase {
      name: string;
      settings: SetSettings;
      questions: SetQuestion[];
      studentId: string;
      attempt: number;
      expected: StudentSet;
    }
    const file = JSON.parse(readFileSync(join(__dirname, 'question-set.vectors.json'), 'utf8')) as {
      cases: VectorCase[];
    };
    it('has at least 12 cases', () => expect(file.cases.length).toBeGreaterThanOrEqual(12));
    it.each(file.cases.map((c) => [c.name, c] as const))('%s', (_name, c) => {
      expect(studentQuestionSet(c.settings, c.questions, c.studentId, c.attempt)).toEqual(c.expected);
    });
  });
});
