import { formatMarks, parseMarks, percentOf } from './marks';
import { numericEquals } from './numeric-answer';
import { StudentSet } from './question-set';

/**
 * Pure grading derivation. Every function here is a function of the *set* of its inputs: the
 * arrival order of submissions and grade events never changes the result (Review Focus 1/2).
 * Marks arithmetic is bigint hundredths via ./marks only.
 */

export type ResultStatus = 'in_progress' | 'submitted' | 'timed_out' | 'blocked';

export interface AnswerIn {
  questionId: string;
  selectedOption: number | null;
  numericAnswer: string | null;
  numericMarkedCorrect: boolean | null;
  textAnswer: string | null;
  photoIds: string[];
  answeredAt: string | null;
}

export interface Submission {
  id: string;
  source: 'online' | 'paper';
  attempt: number;
  revision: number;
  status: ResultStatus;
  payloadHash: string;
  answers: AnswerIn[];
  overrideScore: string | null;
  /** The exam's status when the submission was stored (R12). */
  examStatusAtReceipt: string;
}

export interface GradeEvent {
  id: string;
  questionId: string;
  marks: string;
  feedback: string | null;
  actorId: string;
  /** least(clientTs, server now + 5 min), computed at write. */
  effectiveTs: Date;
}

export interface GradedQuestion {
  id: string;
  type: 'mcq' | 'numeric' | 'essay';
  isBonus: boolean;
  marks: string;
  correctOptions: number[];
  acceptedAnswers: string[];
  cancelled: boolean;
}

/**
 * An answer with its grade. For an answer to a question outside the student's set
 * (`unknownAnswerIds`) the answer is kept but ungraded: `isCorrect` and `awardedMarks` are null.
 */
export interface AnswerOut extends AnswerIn {
  isCorrect: boolean | null;
  awardedMarks: string | null;
  feedback: string | null;
  gradedBy: string | null;
  /** ISO effective ts of the winning essay grade. */
  gradedAt: string | null;
}

export interface Derived {
  totalMarks: string;
  autoScore: string;
  essayScore: string;
  bonusEarned: string;
  score: string;
  bonus: string;
  effectiveScore: string;
  percentage: string;
  essaysTotal: number;
  essaysGraded: number;
  answers: AnswerOut[];
  unknownAnswerIds: string[];
}

const cmpStr = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0);

/** > 0 when `a` beats `b`. */
function compareSubmissions(a: Submission, b: Submission): number {
  return (
    (a.source === 'online' ? 1 : 0) - (b.source === 'online' ? 1 : 0) ||
    a.attempt - b.attempt ||
    a.revision - b.revision ||
    cmpStr(a.payloadHash, b.payloadHash) ||
    // Total-order backstop (not in the spec): identical (source, attempt, revision, hash) means an
    // identical payload, so either choice derives the same result; the smaller id keeps it stable.
    cmpStr(b.id, a.id)
  );
}

/**
 * The winning submission: max by (online over paper, attempt, revision, payloadHash) among the
 * eligible ones. R12: a submission received while the exam was `draft` (a teacher trying the exam
 * on a real student's device) is eligible only while `examStatus` is still `draft`.
 */
export function pickSubmission(subs: Submission[], examStatus: string): Submission | null {
  let best: Submission | null = null;
  for (const s of subs) {
    if (examStatus !== 'draft' && s.examStatusAtReceipt === 'draft') continue;
    if (best === null || compareSubmissions(s, best) > 0) best = s;
  }
  return best;
}

/** Per question, the grade event with the max (effectiveTs, id). */
export function latestGrades(events: GradeEvent[]): Map<string, GradeEvent> {
  const out = new Map<string, GradeEvent>();
  for (const e of events) {
    const cur = out.get(e.questionId);
    if (!cur) {
      out.set(e.questionId, e);
      continue;
    }
    const dt = e.effectiveTs.getTime() - cur.effectiveTs.getTime();
    if (dt > 0 || (dt === 0 && e.id > cur.id)) out.set(e.questionId, e);
  }
  return out;
}

function earned(q: GradedQuestion, a: AnswerIn | undefined, grades: Map<string, GradeEvent>): bigint {
  const marks = parseMarks(q.marks);
  if (q.cancelled) return marks;
  switch (q.type) {
    case 'mcq':
      return a?.selectedOption != null && q.correctOptions.includes(a.selectedOption) ? marks : 0n;
    case 'numeric': {
      const ok = a?.numericMarkedCorrect ?? (a?.numericAnswer != null && numericEquals(a.numericAnswer, q.acceptedAnswers));
      return ok ? marks : 0n;
    }
    case 'essay': {
      const g = grades.get(q.id);
      if (!g) return 0n;
      // min(grade, marks) is enforced at write; capping again on read covers a later marks reduction.
      const given = parseMarks(g.marks);
      return given < marks ? given : marks;
    }
  }
}

/**
 * Score a submission against the student's set. `grades` is `latestGrades(...)`; `manualBonus`
 * is the result's teacher bonus (marks string). Throws if a set question is missing from
 * `questions` (the set is derived from the same snapshot, so that is a programming error).
 *
 * `paperTotal` is what a paper exam without questions is marked out of: the teacher corrected the papers by hand, so the
 * typed score is all there is. A set with questions counts theirs.
 */
export function deriveResult(
  set: StudentSet,
  questions: Map<string, GradedQuestion>,
  sub: Submission,
  grades: Map<string, GradeEvent>,
  manualBonus: string,
  paperTotal: string | null = null,
): Derived {
  const lookup = (id: string): GradedQuestion => {
    const q = questions.get(id);
    if (!q) throw new Error(`Question ${id} of the student set is missing`);
    return q;
  };
  // First answer per question wins (the submit schema rejects duplicates).
  const answerOf = new Map<string, AnswerIn>();
  for (const a of sub.answers) if (!answerOf.has(a.questionId)) answerOf.set(a.questionId, a);

  const inSet = new Set([...set.questionIds, ...set.bonusIds]);
  const earnedOf = new Map<string, bigint>();
  for (const id of inSet) earnedOf.set(id, earned(lookup(id), answerOf.get(id), grades));

  let totalMarks = 0n;
  let autoScore = 0n;
  let essayScore = 0n;
  for (const id of set.questionIds) {
    const q = lookup(id);
    totalMarks += parseMarks(q.marks);
    if (q.type === 'essay') essayScore += earnedOf.get(id)!;
    else autoScore += earnedOf.get(id)!;
  }
  if (set.questionIds.length === 0 && sub.source === 'paper' && paperTotal !== null) totalMarks = parseMarks(paperTotal);
  let bonusEarned = 0n;
  for (const id of set.bonusIds) bonusEarned += earnedOf.get(id)!;

  const score = sub.overrideScore !== null ? parseMarks(sub.overrideScore) : autoScore + essayScore;
  const bonus = bonusEarned + parseMarks(manualBonus);
  const raw = score + bonus;
  const effective = raw < 0n ? 0n : raw > totalMarks ? totalMarks : raw;

  // A cancelled essay earns full marks without a grade, so it never needs grading (R4): it counts
  // in neither essaysTotal nor essaysGraded and cannot hold a result in pending.
  const essayIds = [...inSet].filter((id) => {
    const q = lookup(id);
    return q.type === 'essay' && !q.cancelled;
  });

  const unknownAnswerIds: string[] = [];
  const answers: AnswerOut[] = sub.answers.map((a) => {
    if (!inSet.has(a.questionId)) {
      unknownAnswerIds.push(a.questionId);
      return { ...a, isCorrect: null, awardedMarks: null, feedback: null, gradedBy: null, gradedAt: null };
    }
    const q = lookup(a.questionId);
    const e = earnedOf.get(a.questionId)!;
    const marks = parseMarks(q.marks);
    const g = q.type === 'essay' ? grades.get(q.id) : undefined;
    return {
      ...a,
      isCorrect: e === marks && marks > 0n,
      awardedMarks: formatMarks(e),
      feedback: g?.feedback ?? null,
      gradedBy: g?.actorId ?? null,
      gradedAt: g ? g.effectiveTs.toISOString() : null,
    };
  });

  return {
    totalMarks: formatMarks(totalMarks),
    autoScore: formatMarks(autoScore),
    essayScore: formatMarks(essayScore),
    bonusEarned: formatMarks(bonusEarned),
    score: formatMarks(score),
    bonus: formatMarks(bonus),
    effectiveScore: formatMarks(effective),
    percentage: percentOf(effective, totalMarks),
    essaysTotal: essayIds.length,
    essaysGraded: essayIds.filter((id) => grades.has(id)).length,
    answers,
    unknownAnswerIds,
  };
}

/**
 * Competition ranking ("1224") on percentage, descending. Non-rankable rows (pending essays,
 * blocked) → null and never affect anyone else's rank.
 */
export function competitionRanks(rows: { id: string; percentage: string; rankable: boolean }[]): Map<string, number | null> {
  const ranked = rows.filter((r) => r.rankable).map((r) => parseMarks(r.percentage));
  const out = new Map<string, number | null>();
  for (const r of rows) {
    if (!r.rankable) {
      out.set(r.id, null);
      continue;
    }
    const p = parseMarks(r.percentage);
    out.set(r.id, 1 + ranked.filter((x) => x > p).length);
  }
  return out;
}
