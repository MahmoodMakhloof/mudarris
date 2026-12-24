import { createHash } from 'crypto';

/**
 * The deterministic per-student question set. This is a portable algorithm: the Dart client
 * (Phase 3) implements it byte-for-byte and must reproduce every case in
 * `question-set.vectors.json`. Do not change it without regenerating the vectors and bumping
 * the client.
 *
 *   R3: every uuid input (examId, studentId, question ids, smartStudents[].studentId,
 *   bonusStudentIds) is lowercased first; all hashing, sorting, matching and the returned
 *   ids use the lowercased values.
 *   H(parts...)  = lowercase hex sha256 of parts joined by '|' (UTF-8)
 *   seedKey      = attempt == 0 ? studentId : studentId + '#' + attempt
 *   byPos(xs)    = xs sorted by position, then id (code-unit string compare)
 *   byKey(p, xs) = xs sorted by H(p, examId, seedKey, q.id) ascending (string compare)
 */

export interface SetQuestion {
  id: string;
  position: number;
  type: 'mcq' | 'numeric' | 'essay';
  isBonus: boolean;
  difficulty: 'easy' | 'medium' | 'hard';
  optionCount: number;
  optionsInImage: boolean;
}

export interface SetSettings {
  examId: string;
  questionsPerStudent: number | null;
  essaysPerStudent: number | null;
  shuffleQuestions: boolean;
  shuffleOptions: boolean;
  smartStudents: { studentId: string; hardCount: number | null }[];
  bonusStudentIds: string[];
}

export interface StudentSet {
  /** Auto-graded questions, then essays. */
  questionIds: string[];
  bonusIds: string[];
  /** Displayed order of option indexes, only for shuffled MCQs in this student's set. */
  optionOrder: Record<string, number[]>;
  /** 100..999, printed on the paper ("model"); depends on exam and student only. */
  modelNumber: number;
}

const H = (...parts: string[]): string => createHash('sha256').update(parts.join('|'), 'utf8').digest('hex');

const cmp = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0);

/**
 * Printed models (أ, ب, ج…): model `n` (from 1) of an exam is the set of a student who does not exist, with this id. It is
 * a uuid like any other, so `studentQuestionSet(settings, questions, paperModelSeed(examId, n), 0)` is the order of that
 * model on every device and on the server. Only for an exam where `sameQuestionsForAll`: a model changes the order, never
 * which questions somebody gets.
 */
export function paperModelSeed(examId: string, model: number): string {
  const h = H('paper-model', examId.toLowerCase(), String(model));
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`;
}

/** Whether every student gets the same questions, in whatever order. */
export function sameQuestionsForAll(
  s: Pick<SetSettings, 'questionsPerStudent' | 'essaysPerStudent' | 'bonusStudentIds'>,
  questions: readonly Pick<SetQuestion, 'type' | 'isBonus'>[],
): boolean {
  const auto = questions.filter((q) => !q.isBonus && q.type !== 'essay').length;
  const essays = questions.filter((q) => !q.isBonus && q.type === 'essay').length;
  const bonus = questions.length - auto - essays;
  return (
    (s.questionsPerStudent === null || s.questionsPerStudent < 1 || s.questionsPerStudent >= auto) &&
    (s.essaysPerStudent === null || s.essaysPerStudent < 0 || s.essaysPerStudent >= essays) &&
    (bonus === 0 || s.bonusStudentIds.length === 0)
  );
}

function byPos<T extends SetQuestion>(xs: readonly T[]): T[] {
  return [...xs].sort((a, b) => a.position - b.position || cmp(a.id, b.id));
}

function byKey<T extends SetQuestion>(p: string, examId: string, seedKey: string, xs: readonly T[]): T[] {
  const keyed = xs.map((q) => ({ q, k: H(p, examId, seedKey, q.id) }));
  keyed.sort((a, b) => cmp(a.k, b.k));
  return keyed.map((x) => x.q);
}

export function studentQuestionSet(
  settings: SetSettings,
  questions: SetQuestion[],
  rawStudentId: string,
  attempt: number,
): StudentSet {
  const s: SetSettings = {
    ...settings,
    examId: settings.examId.toLowerCase(),
    smartStudents: settings.smartStudents.map((x) => ({ ...x, studentId: x.studentId.toLowerCase() })),
    bonusStudentIds: settings.bonusStudentIds.map((id) => id.toLowerCase()),
  };
  const qs = questions.map((q) => ({ ...q, id: q.id.toLowerCase() }));
  const studentId = rawStudentId.toLowerCase();
  const seedKey = attempt === 0 ? studentId : `${studentId}#${attempt}`;
  const auto = byPos(qs.filter((q) => !q.isBonus && q.type !== 'essay'));
  const essays = byPos(qs.filter((q) => !q.isBonus && q.type === 'essay'));
  const bonus = byPos(qs.filter((q) => q.isBonus));

  const qps = s.questionsPerStudent;
  const n = qps !== null && qps >= 1 && qps < auto.length ? qps : auto.length;
  const pool = byKey('subset', s.examId, seedKey, auto);
  let selected: SetQuestion[];
  if (n === auto.length) {
    selected = pool;
  } else {
    const hard = pool.filter((q) => q.difficulty === 'hard');
    const rest = pool.filter((q) => q.difficulty !== 'hard');
    const smart = s.smartStudents.find((x) => x.studentId === studentId);
    let want = smart ? (smart.hardCount !== null && smart.hardCount > 0 ? smart.hardCount : Math.floor(n / 5)) : 0;
    want = Math.min(want, n);
    const take = Math.min(hard.length, want);
    selected = [...hard.slice(0, take), ...rest.slice(0, n - take)];
    if (selected.length < n) selected.push(...hard.slice(take, take + n - selected.length));
  }
  const ordered = s.shuffleQuestions ? byKey('order', s.examId, seedKey, selected) : byPos(selected);

  const eps = s.essaysPerStudent;
  const m = eps !== null && eps >= 0 && eps < essays.length ? eps : essays.length;
  const picked =
    m < essays.length || s.shuffleQuestions
      ? byKey('essays', s.examId, seedKey, essays).slice(0, m)
      : essays.slice(0, m);

  const bonusIds =
    s.bonusStudentIds.length === 0 || s.bonusStudentIds.includes(studentId) ? bonus.map((q) => q.id) : [];

  const shown = [...ordered, ...picked, ...bonus.filter((q) => bonusIds.includes(q.id))];
  const optionOrder: Record<string, number[]> = {};
  if (s.shuffleOptions) {
    for (const q of shown) {
      if (q.type !== 'mcq' || q.optionsInImage) continue;
      const keyed = Array.from({ length: q.optionCount }, (_, i) => ({
        i,
        k: H('options', s.examId, seedKey, q.id, String(i)),
      }));
      keyed.sort((a, b) => cmp(a.k, b.k));
      optionOrder[q.id] = keyed.map((x) => x.i);
    }
  }

  const modelNumber = 100 + (parseInt(H('model', s.examId, studentId).slice(0, 8), 16) % 900);
  return { questionIds: [...ordered, ...picked].map((q) => q.id), bonusIds, optionOrder, modelNumber };
}
