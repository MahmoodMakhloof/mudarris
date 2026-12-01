import { createHash } from 'node:crypto';
import { Inject, Injectable, Logger } from '@nestjs/common';
import type { Kysely, Transaction } from 'kysely';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { canonicalJson } from '../common/canonical-json';
import { KYSELY } from '../db/kysely';
import type { DB, ExamQuestionContent } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { TenantStorage } from '../storage/tenant-storage';
import { withTenant } from '../tenancy/with-tenant';
import { formatMarks, parseMarks } from './marks';

export type ExamFileSet = 'questions' | 'essays';

/** One frozen exam question (an exam_questions row, camelCased). */
export interface SnapshotQuestion {
  id: string;
  position: number;
  type: 'mcq' | 'numeric' | 'essay';
  isBonus: boolean;
  /** Marks string with 2 decimals, as numeric(7,2) reads back. */
  marks: string;
  difficulty: 'easy' | 'medium' | 'hard' | null;
  content: ExamQuestionContent;
  correctOptions: number[] | null;
  acceptedAnswers: string[] | null;
  cancelled: boolean;
}

export interface BuiltExamFile {
  /** sha256 hex of canonicalJson({examId, set, questions}) — the file without its own `hash`. */
  hash: string;
  /** canonicalJson({examId, set, hash, questions}) as UTF-8. */
  body: Buffer;
  /** Image ids the file references (question and explanation images). */
  imageIds: string[];
}

/**
 * The questions (or essays) file of an exam; null when the set is empty. `questions` keeps every
 * question with its answer key; `essays` keeps only type 'essay' and omits the key fields.
 * Pure and deterministic: exam.set_questions stores this hash, the file routes rebuild and compare.
 */
export function buildExamFile(examId: string, set: ExamFileSet, snapshot: SnapshotQuestion[]): BuiltExamFile | null {
  const chosen = [...snapshot]
    .filter((q) => set === 'questions' || q.type === 'essay')
    .sort((a, b) => a.position - b.position);
  if (chosen.length === 0) return null;
  const questions = chosen.map((q) => {
    const common = { id: q.id, position: q.position, type: q.type, isBonus: q.isBonus, marks: q.marks, difficulty: q.difficulty, ...q.content, cancelled: q.cancelled };
    return set === 'questions' ? { ...common, correctOptions: q.correctOptions, acceptedAnswers: q.acceptedAnswers } : common;
  });
  const hash = createHash('sha256').update(canonicalJson({ examId, set, questions }), 'utf8').digest('hex');
  const imageIds = chosen.flatMap((q) => [q.content.imageId, q.content.explanationImageId]).filter((id): id is string => id != null);
  return { hash, body: Buffer.from(canonicalJson({ examId, set, hash, questions }), 'utf8'), imageIds: [...new Set(imageIds)] };
}

/** Largest marks_pool numeric(7,2) holds, in hundredths. */
const MAX_POOL = 999_999n;

/**
 * The exams-row question summary cache; null pool when it would overflow numeric(7,2). R8: the pool
 * counts cancelled questions (they award full marks to everyone), so it matches a result's totalMarks.
 */
export function examSummary(snapshot: SnapshotQuestion[]) {
  let pool = 0n;
  for (const q of snapshot) if (!q.isBonus) pool += parseMarks(q.marks);
  return {
    questionCount: snapshot.length,
    essayCount: snapshot.filter((q) => q.type === 'essay').length,
    bonusCount: snapshot.filter((q) => q.isBonus).length,
    marksPool: pool > MAX_POOL ? null : formatMarks(pool),
  };
}

const logger = new Logger('ExamFiles');
const notFound = () => apiError(404, 'not_found', 'Exam not found');
const forbidden = () => apiError(403, 'forbidden', 'You do not have permission to do this');

/**
 * Question files served via signed URLs. Files are content-addressed
 * (t/<tenant>/exams/<examId>/<set>-<sha256>.json) and written on the first URL request, after the
 * read transaction has ended (never inside a DB transaction).
 */
@Injectable()
export class ExamFilesService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly storage: TenantStorage,
  ) {}

  /** The exam's current file for `set`, or null when the set is empty. Throws if the snapshot no longer matches the stored hash. */
  async file(
    trx: Transaction<DB>,
    tenantId: string,
    examId: string,
    set: ExamFileSet,
  ): Promise<{ key: string; body: Buffer; sha256: string; imageIds: string[] } | null> {
    const exam = await trx.selectFrom('exams').select(['questions_hash', 'essays_hash']).where('id', '=', examId).executeTakeFirst();
    if (!exam) return null;
    const stored = set === 'questions' ? exam.questions_hash : exam.essays_hash;
    const built = buildExamFile(examId, set, await loadSnapshot(trx, examId));
    if ((built?.hash ?? null) !== stored) {
      // A write changed exam_questions without rebuilding the hashes (exam.set_questions / exam.regrade must).
      logger.error(`exam_file_out_of_date examId=${examId} set=${set} stored=${stored ?? 'null'} built=${built?.hash ?? 'null'}`);
      throw apiError(500, 'exam_file_out_of_date', 'The exam file is out of date');
    }
    if (!built) return null;
    return { key: this.storage.examFileKey(tenantId, examId, set, built.hash), body: built.body, sha256: built.hash, imageIds: built.imageIds };
  }

  /** GET /exams/:id/{questions,essays}-url. */
  async signedFile(user: AccessClaims, examId: string, set: ExamFileSet): Promise<{ url: string; expiresAt: string; hash: string; bytes: number }> {
    const f = await this.read(user, examId, set);
    await this.storage.ensure(user.tid, f.key, f.body, 'application/json');
    const u = await this.storage.getUrl(user.tid, f.key);
    return { url: u.url, expiresAt: u.expiresAt, hash: f.sha256, bytes: f.body.length };
  }

  /** POST /exams/:id/image-urls?set=: read URLs for the requested ids the set's file references; the rest are `unknown`. */
  async imageUrls(user: AccessClaims, examId: string, set: ExamFileSet, imageIds: string[]) {
    const f = await this.read(user, examId, set);
    const referenced = new Set(f.imageIds);
    const known = imageIds.filter((id) => referenced.has(id));
    return {
      items: await Promise.all(known.map(async (imageId) => ({ imageId, ...(await this.storage.getUrl(user.tid, this.storage.bankImageKey(user.tid, imageId))) }))),
      unknown: imageIds.filter((id) => !referenced.has(id)),
    };
  }

  /** Audience check + file build in one repeatable-read snapshot. 404 for unknown, other-tenant, deleted or empty. */
  private read(user: AccessClaims, examId: string, set: ExamFileSet) {
    return withTenant(
      this.db,
      user.tid,
      async (trx) => {
        const exam = await trx.selectFrom('exams').select('status').where('id', '=', examId).executeTakeFirst();
        if (!exam || exam.status === 'deleted') throw notFound();
        if (!mayRead(user, set, exam.status)) throw forbidden();
        const f = await this.file(trx, user.tid, examId, set);
        if (!f) throw notFound();
        return f;
      },
      { isolation: 'repeatable read' },
    );
  }
}

/**
 * questions: owner, run_exams or create_exams. essays: those, or grade_exams once the exam is finished
 * (a grader must not see essay prompts while students are still answering them).
 */
function mayRead(user: AccessClaims, set: ExamFileSet, status: string): boolean {
  if (user.role === 'owner') return true;
  const has = (p: Permission) => user.perms.includes(p);
  if (has(Permission.RunExams) || has(Permission.CreateExams)) return true;
  return set === 'essays' && has(Permission.GradeExams) && status === 'finished';
}

/** The exam's frozen questions in position order. */
export async function loadSnapshot(trx: Transaction<DB>, examId: string): Promise<SnapshotQuestion[]> {
  const rows = await trx
    .selectFrom('exam_questions')
    .select(['id', 'position', 'type', 'is_bonus', 'marks', 'difficulty', 'content', 'correct_options', 'accepted_answers', 'cancelled'])
    .where('exam_id', '=', examId)
    .orderBy('position')
    .execute();
  return rows.map((r) => ({
    id: r.id,
    position: r.position,
    type: r.type,
    isBonus: r.is_bonus,
    marks: r.marks,
    difficulty: r.difficulty,
    content: r.content,
    correctOptions: r.correct_options,
    acceptedAnswers: r.accepted_answers,
    cancelled: r.cancelled,
  }));
}
