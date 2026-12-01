# Mudarris Phase 2c — Exams (Question Bank, Exams, Results, Essays) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The server side of Badawy's exam system, made multi-tenant and safe for offline devices. It covers:
- a question bank (MCQ with extra correct options and options drawn in the image, numeric with accepted answers, and essay questions);
- online and paper exams, with random per-student selection, smart students, bonus questions and essay grader splits;
- exam results keyed by (exam, student), derived on the server from an append-only submission ledger;
- essay grading as an idempotent, order-independent event ledger, with teacher approval gating what families will see;
- the regrade path (answer-key fix, cancelled question) with percentage and rank recomputation;
- a per-tenant LAN-exam HMAC secret issued and rotated by the API;
- a results summary/ranking endpoint.

Exam questions never enter the change feed. Devices fetch them as content-addressed objects through short-lived signed URLs from tenant-prefixed S3-compatible storage.

**Architecture:** Builds on Phase 2b (`apps/api`, branch `main` at `cb5643d`).
- **Module.** A new `src/exams/` module registers its handlers in `CommandRegistry` and its feed entities (`question_bank`, `exams`, `exam_results`) in `FeedRegistry` (R7). Every synced write runs in `SyncWriter.run` under the tenant seq lock (R6), so all writers of one tenant are serialised.
- **Results.** `exam_results` rows hold **cached derived columns** (winning submission, graded answers, score, bonus, percentage, rank, essay state, family visibility). They are written only by `ExamResults.recompute` and `ExamResults.rerank`. `recompute` re-reads the result's whole ledger (`exam_result_submissions`, `essay_grade_events`) and runs the pure functions in `src/exams/grading.ts`. Any arrival order of the same events therefore gives the same row, the same pattern as 2b's `InvoiceLedger.recompute`.
- **Question selection.** Selection is a pure, portable function of `(exam settings, question ids, studentId, attempt)` built on SHA-256 sort keys. No PRNG is used, because Dart's `Random` differs from any JS PRNG. The server, the teacher's LAN server and the paper-sheet printer (Phase 3, Dart) all compute the same set. A committed golden-vector file pins it.
- **Storage.** It sits behind an `ObjectStore` interface:
  - an S3 implementation (MinIO locally, any S3-compatible service in production);
  - an in-process `MemoryObjectStore` fake for tests, which really signs and verifies URLs and their expiry, so no container is needed in CI or on a full disk.
  - `TenantStorage` is the only caller. It builds every key under `t/<tenantId>/` and refuses any other key.
- **Not synced.** `exam_questions`, the two ledgers and LAN secrets are tenant tables with RLS but no change feed (catalog `NOT_SYNCED`).

**Tech Stack:** The Phase 2b stack plus `@aws-sdk/client-s3` and `@aws-sdk/s3-request-presigner` (exact pinned versions, at least two weeks old). Marks use `bigint` hundredths in TypeScript and `numeric(7,2)` in Postgres, using the same discipline as money.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md`:
- §3.3 (the Family app shows exams and the graded essay paper; the student entry runs the LAN exam);
- §4.1 (S3-compatible storage, tenant-prefixed keys, short-lived signed URLs);
- §5 (exam result = natural key (exam, enrollment); `exam_result.submit`/`essay.grade` commands; "exam questions stay off the general feed"; exam-result commands are always accepted for a suspended tenant);
- §6 (essay grading/approval and score recompute move out of SQL);
- §7 (exam LAN: per-tenant HMAC secret issued by the API).

Rulings: `docs/decisions/phase1-rulings.md`, `phase2a-rulings.md`, `phase2b-rulings.md`.

Port reference (read-only), `~/Projects/DM` branch `feat/exam-integrity`:
- `apps/tutoring_app/lib/features/exams/domain/{entities/exam_entity.dart, services/student_question_set.dart, services/essay_grading.dart, services/essay_assignment.dart, services/paper_sheet_grading.dart}`;
- `.../question_bank/domain/entities/question_entity.dart`;
- `.../exam_server/data/exam_app_proof.dart`;
- `supabase/migrations/20261116000006_essay_grading_shares.sql` (`essay_grade_events`, `record_essay_grade`), `20261117000000_essay_grade_recompute_score.sql`, `20261121000100_approve_essay_result.sql`, `20261116000007_exam_essays_storage.sql`, `20261123000000_exam_questions_storage.sql`, `20260619000000_exam_result_bonus.sql`.

## Global Constraints

Inherited unchanged from Phase 1, 2a and 2b:
- **Tenancy:** RLS on every tenant table via `enable_tenant_rls`. Composite tenant FKs (P1-R13). `APP_GRANTS` allow-list. `enable_change_feed` on synced tables, and every unsynced tenant table is listed in `NOT_SYNCED` with a reason comment.
- **Errors and audit:**
  - Server-stamped `updated_at`. Errors use `{error:{code,message}}`.
  - Cross-tenant ids → `not_found`, byte-identical to the response for a random uuid.
  - Audit is written in the same transaction as the change.
- **Engine rules (2a):** R4 `jsonb` only. R6 `SyncWriter.run`. R7 registries. R8 a 4xx becomes a stored rejection. R9 relative seqs in tests. R10 a schema throw → `validation_failed`. R12 every payload uuid via `zUuid`, and natural keys converge. P2a-R2 every route is `@Public`/`@AuthenticatedOnly`/`@RequirePermission` (fail closed).
- **Migrations** continue at `0024`. Never edit `0001`–`0023`.
- **Test infra:** the template-DB jest `globalSetup`, pool max 4, `maxWorkers 4`, 120 s `beforeAll`/`afterAll`.

Exam-specific (exact values):
- **Marks** are JSON decimal strings matching `^\d{1,4}(\.\d{1,2})?$` (≤ `9999.99`) and Postgres `numeric(7,2)`.
  - Percentages are strings `^\d{1,3}\.\d{2}$` (0.00–100.00), `numeric(5,2)`.
  - TypeScript arithmetic happens only in `src/exams/marks.ts` (`bigint` hundredths). Never `Number()`/`parseFloat`/`+` on marks.
  - Percentage = half-up to 0.01: `pctH = (eff * 10000n * 2n + total) / (2n * total)` on hundredths. `total = 0` → `0.00`.
- **Natural ids:**
  - Namespace `EXAM_ID_NAMESPACE = 'a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54'`.
  - `examResultId(examId, studentId)` = uuid v5 of `exam_result|<examId lc>|<studentId lc>`.
  - `examQuestionId(examId, bankQuestionId)` = uuid v5 of `exam_question|<examId lc>|<bankQuestionId lc>`.
  - Phase 3 ships the same functions in Dart.
- **Event ids:**
  - A submission id and an essay-grade event id are the `commandId` of the command that created them. The PK backstops `sync_commands` idempotency.
  - Grade ordering time is `effective_ts = least(clientTs, date_trunc('milliseconds', now()) + interval '5 minutes')`, the money clamp.
- **Question limits:**
  - MCQ `optionCount` 2..6. `options` has exactly `optionCount` strings, each 0..500 chars; an empty string is allowed only with `optionsInImage`.
  - `correctOptions`: 1..`optionCount` distinct ints in `[0, optionCount)`. The first is the primary answer and the rest are Badawy's "extra correct options".
  - Numeric `acceptedAnswers`: 1..10 strings, each accepted by `normalizeNumeric`.
  - Text: `text`/`textAr` ≤ 5000 chars. At least one of `text`, `textAr`, `imageId` is required.
  - `tags` ≤ 20 strings of 1..40 chars. `difficulty` is `easy|medium|hard`.
- **Exam limits:**
  - Questions per exam ≤ 300. `durationMinutes` 1..600. Participants ≤ 500.
  - `smartStudents` ≤ 200, with `hardCount` 0..300 or null.
  - `essayGraders` ≤ 20 entries × ≤ 300 question ids.
- **Submission limits:** `answers` ≤ 300, `tabSwitches` ≤ 500, `photoIds` ≤ 10 per answer, `textAnswer` ≤ 5000, `numericAnswer` ≤ 40.
- **Object storage:**
  - Keys:
    - `t/<tenantId>/qbank/<imageId>`
    - `t/<tenantId>/exams/<examId>/questions-<sha256hex>.json`
    - `t/<tenantId>/exams/<examId>/essays-<sha256hex>.json`
    - `t/<tenantId>/exams/<examId>/answers/<studentId>/<photoId>`
    - Every segment is a lowercase uuid or `questions-|essays-<64 hex>.json`.
  - TTL: signed GET **300 s**, signed PUT **600 s**.
  - Uploads: `image/jpeg|image/png|image/webp` only. Bank image ≤ **2 097 152** bytes, answer photo ≤ **5 242 880** bytes. A PUT URL signs both `Content-Type` and `Content-Length`.
- **LAN secret:**
  - 32 random bytes, base64url. Stored AES-256-GCM under `CODE_ENC_KEY` (reuse `encryptCode`/`decryptCode`).
  - A rotated-out version stays valid for **24 h** (`LAN_SECRET_GRACE_MS = 86_400_000`).
  - Proof = `hex(HMAC-SHA256(secret, "mudarris-exam|v<version>|<nonce>"))`.
- **Never refuse student work:**
  - `exam_result.submit` and `essay.grade` are accepted for any tenant status, any exam status (including a soft-deleted exam), and an off-roster student of the tenant (flagged `offRoster: true`).
  - They are rejected only for an unknown or cross-tenant exam or student (`not_found`), a schema failure, or permission.
- **Append-only:** `exam_result_submissions` and `essay_grade_events` are granted `SELECT, INSERT` only. A catalog test asserts that `UPDATE`/`DELETE` fail with `42501`.
- **Permissions:**

  | Command / route | Permission |
  |---|---|
  | `question.create`, `question.patch`, `entity.delete {entity:'question'}`, bank image URLs | `create_exams` |
  | `exam.create`, `exam.patch`, `exam.set_questions`, `exam.regrade`, `exam_result.approve`, `entity.delete {entity:'exam'}` | `create_exams` |
  | `exam.set_status`, `exam_result.submit`, `GET /exams/lan-secret` | `run_exams` |
  | `essay.grade`, `exam_result.record_paper`, `exam_result.set_bonus` | `grade_exams` |
  | `GET /exams/:id/questions-url`, `POST /exams/:id/image-urls?set=questions` | any of `run_exams`, `create_exams` |
  | `GET /exams/:id/essays-url`, `POST /exams/:id/image-urls?set=essays` | any of `grade_exams`, `run_exams`, `create_exams` (`grade_exams` alone: only once the exam is `finished`) |
  | `POST /exams/:id/answer-photos/upload-urls` | any of `run_exams`, `grade_exams` |
  | `POST /exams/:id/answer-photos/read-urls` | any of `grade_exams`, `view_results` |
  | `GET /exams/:id/results/summary` | `view_results` |
  | `POST /exams/lan-secret/rotate` | `manage_settings` |

  | Feed entity | View permission |
  |---|---|
  | `question_bank` | `create_exams` |
  | `exams` | `view_exams` |
  | `exam_results` | `view_results` |

- **New rejection codes:** `exam_locked`, `invalid_transition`, `not_an_essay`, `marks_exceed_question`, `typed_score_with_essays`, `result_is_online`, `result_not_found`.
- **Audit actions** (add to `AUDIT_ACTIONS`): `question.created`, `question.patched`, `question.deleted`, `exam.created`, `exam.patched`, `exam.questions_set`, `exam.status_changed`, `exam.deleted`, `exam.regraded`, `exam_result.submitted`, `exam_result.paper_recorded`, `exam_result.bonus_set`, `exam_result.approved`, `exam_result.grade_changed`, `exam_result.divergent_submission`, `essay.graded`, `exam_lan_secret.rotated`.
  - Grade audits carry `before`/`after` of `{score, bonus, effectiveScore, totalMarks, percentage, rank, essayState}`.
- **New env:**
  - `STORAGE_DRIVER` (`s3|memory`, default `memory`; boot refuses `memory` when `NODE_ENV=production`).
  - `S3_ENDPOINT`, `S3_REGION` (default `us-east-1`), `S3_BUCKET`, `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` (all required when the driver is `s3`), `S3_FORCE_PATH_STYLE` (boolean, default `false`; `true` for MinIO).
  - Add them to `.env.example` and `deploy/.env.example`. `createTestApp` forces `STORAGE_DRIVER=memory`.

## Review Focus

1. **Two devices grade the same essay offline.**
   - Setup: the teacher (A) gives Q7 `"5.00"` at clientTs 10:00. An assistant (B) gives Q7 `"7.00"` at clientTs 10:05. B's batch arrives first.
   - Expected: the answer reads `awardedMarks "7.00"`, `gradedBy` B, and the score includes 7.
   - Both events are stored, and every arrival order of {A, B} gives an identical row.
   - An equal-clientTs tie is broken by the larger event id.
   - Replaying both batches adds no seq, event or audit.
   - A grade `"9.00"` on a 6-mark question → `marks_exceed_question`.
   - Tests: Task 3 (pure permutations) and Task 7 (commands).
2. **A result submitted twice from a flaky LAN relay.**
   - The LAN server sends S(rev 3, `submitted`) twice under two command ids, then a stale S(rev 2, `in_progress`) arrives.
   - Expected: one result and one stored rev-3 submission (the second is `applied` with `data.duplicate: true`, no seq). Rev 2 is stored but never wins: status `submitted`, score from rev 3.
   - All 6 arrival orders of {S3, S3′, S2} give an identical row.
   - A rev-3 resend with **different** answers is stored. The larger `payloadHash` wins deterministically, and one `exam_result.divergent_submission` audit is written.
   - Tests: Task 3 and Task 6.
3. **Questions leaking through the feed or a signed URL.**
   - After `exam.set_questions` with a sentinel stem `"SENTINEL-STEM-7f3a"` and answer keys, the full owner feed (every entity) contains neither the sentinel nor any `correctOptions`/`acceptedAnswers` key outside `question_bank`.
   - `sync_changes` has no `exam_questions` rows.
   - The `question_bank` feed is not delivered to a `view_exams`-only assistant.
   - A tenant-B exam id → `404 not_found`, byte-identical to a random uuid.
   - A signed GET used 301 s after issue → the fake store returns `403 expired`. The same URL with the tenant segment swapped → `403 signature`.
   - A `grade_exams`-only grader → `403` on `questions-url`, and `403` on `essays-url` until the exam is `finished`.
   - Tests: Task 1 (store) and Task 5 (feed and routes).
4. **Rank and percentage recomputation on regrade.**
   - Setup: three students, 10 one-mark MCQs. A `9.00`/`90.00`, B `8.00`/`80.00`, C `8.00`/`80.00`, so ranks 1, 2, 2. On Q5, A and B chose option 0 (the key) and C chose 2.
   - `exam.regrade {Q5, set_key, correctOptions:[2]}` → A `"80.00"` rank 2, B `"70.00"` rank 3, C `"90.00"` rank 1. Exactly three `exam_results` feed rows, and one `exam.regraded` audit with three before/after pairs.
   - Then `exam.regrade {Q5, cancel}` → A `"90.00"`, B `"80.00"`, C `"90.00"` → ranks 1, 3, 1.
   - A repeated identical regrade adds no seq.
   - `exam_result.set_bonus B "3.00"` → B effective `"10.00"` (capped at total), `"100.00"`, rank 1.
   - Test in Task 9.
5. **Approval gating leaks a pending result.**
   - A mixed exam (8 MCQ + 2 essays). After submit: `essayState 'pending'` and `familyVisible false`. `ExamFamilyReads.resultsForStudent` returns `[]`. An answer-photo read URL for `audience:'family'` → `not_found`.
   - Grading both essays keeps it hidden.
   - `exam_result.approve` → visible, with `familyVisibleAt` set.
   - A later `essay.grade` → still visible, the score changes, and `exam_result.grade_changed` carries before/after.
   - A new winning submission (attempt 1) after approval → back to `pending`/hidden (`familyVisibleAt` kept).
   - Approving a result with an ungraded essay → listed in `data.skipped` with `essays_ungraded` and stays hidden.
   - Test in Task 7.

---

### Task 1: Object storage abstraction

**Files:**
- Create: `apps/api/src/storage/{object-store,memory-object-store,s3-object-store,tenant-storage,storage.module}.ts`, `apps/api/src/storage/memory-object-store.spec.ts`, `apps/api/src/storage/tenant-storage.spec.ts`, `apps/api/test/storage/s3-contract.e2e-spec.ts`
- Modify: `apps/api/src/config/env.ts` (+ `env.spec.ts`), `apps/api/test/support/app.ts` (`STORAGE_DRIVER: 'memory'`), `apps/api/.env.example`, `deploy/.env.example`, `docker-compose.dev.yml` (MinIO under `profiles: ["storage"]`, so a default `up` never pulls it), `apps/api/package.json`

**Interfaces:**
```ts
export const OBJECT_STORE = Symbol('OBJECT_STORE');
export interface ObjectStore {
  put(key: string, body: Buffer, contentType: string): Promise<void>;
  head(key: string): Promise<{ bytes: number; contentType: string } | null>;
  presignGet(key: string, ttlSeconds: number): Promise<{ url: string; expiresAt: Date }>;
  presignPut(key: string, ttlSeconds: number, contentType: string, bytes: number): Promise<{ url: string; expiresAt: Date; headers: Record<string, string> }>;
}
export class MemoryObjectStore implements ObjectStore {          // tests and dev; per-process random HMAC key
  constructor(clock: () => number);
  fetch(url: string, init: { method: 'GET' | 'PUT'; body?: Buffer; headers?: Record<string, string> }):
    Promise<{ status: 200 | 403 | 404 | 413; code?: 'expired' | 'signature' | 'length'; body?: Buffer }>;
}
export const TTL = { get: 300, put: 600 } as const;
export const UPLOAD_LIMITS = { bankImage: 2_097_152, answerPhoto: 5_242_880 } as const;
export const UPLOAD_TYPES = ['image/jpeg', 'image/png', 'image/webp'] as const;
@Injectable() export class TenantStorage {
  bankImageKey(tenantId: string, imageId: string): string;
  examFileKey(tenantId: string, examId: string, file: 'questions' | 'essays', sha256: string): string;
  answerPhotoKey(tenantId: string, examId: string, studentId: string, photoId: string): string;
  getUrl(tenantId: string, key: string): Promise<{ url: string; expiresAt: string }>;
  putUrl(tenantId: string, key: string, contentType: string, bytes: number, limit: number): Promise<{ url: string; expiresAt: string; headers: Record<string, string> }>;
  ensure(tenantId: string, key: string, body: Buffer, contentType: string): Promise<void>; // head → put if missing
}
```
- Memory URL: `http://memory-store.invalid/<key>?m=<GET|PUT>&e=<epochSec>&l=<bytes|"">&t=<contentType|"">&s=<hex HMAC of m|key|e|l|t>`.
- `fetch` returns the following:
  - a bad or missing signature → `403 signature`;
  - `now > e` → `403 expired`;
  - a PUT whose body length ≠ `l` → `413 length`;
  - a GET of a missing key → `404`.
- `S3ObjectStore` uses `PutObjectCommand`/`HeadObjectCommand` and `getSignedUrl`. The presigned PUT includes `ContentType` and `ContentLength` as signed headers.
- `TenantStorage` throws a plain `Error('storage key outside tenant prefix')` for any key that does not start with `t/<tenantId>/`, and for any segment failing `^[0-9a-f-]{36}$|^(questions|essays)-[0-9a-f]{64}\.json$`. This is a programming error, never a client input.

- [ ] **Step 1: Write the failing tests:**
  - `memory-object-store.spec.ts` (Review Focus 3, store part):
    - `presignGet` at t0, then `fetch` at t0+300 s → 200, and at t0+301 s → `403 expired`.
    - Replacing `t/<A>/` with `t/<B>/` in the URL → `403 signature`.
    - A PUT URL for 10 bytes used with 11 → `413 length`. With 10 → 200, after which `head` returns `{bytes: 10, contentType: 'image/jpeg'}`.
  - `tenant-storage.spec.ts`:
    - `answerPhotoKey(A, e, s, p)` equals `t/A/exams/e/answers/s/p`.
    - `getUrl(A, 't/B/…')` throws.
    - A segment `'../x'` throws.
    - `putUrl(…, bytes 5_242_881, UPLOAD_LIMITS.answerPhoto)` throws `apiError(400,'validation_failed')`.
  - `env.spec.ts`: `STORAGE_DRIVER=s3` without `S3_BUCKET` → throws `/S3_BUCKET/`. `NODE_ENV=production` with `memory` → throws `/STORAGE_DRIVER/`.
  - `s3-contract.e2e-spec.ts` uses `describe.skip` unless `S3_TEST_ENDPOINT` is set. Against MinIO: a PUT through the presigned URL with a wrong `Content-Length` fails, and a GET after expiry (TTL 1 s, then wait 2 s) fails.
- [ ] **Step 2:** Run `pnpm -C apps/api test -- storage env` → FAIL.
- [ ] **Step 3:** Implement. The `StorageModule` factory picks the driver from `ENV`. MinIO stays optional: disk is tight on dev machines and CI runs the contract test only where a MinIO service is configured.
- [ ] **Step 4:** Run → PASS. Commit `feat(storage): tenant-prefixed object store with signed URLs (S3 + in-process fake)`.

### Task 2: Marks, ids, numeric answers, per-student question set (pure)

**Files:**
- Create: `apps/api/src/exams/{marks,exam-ids,numeric-answer,question-set}.ts` and their `.spec.ts` files, `apps/api/src/exams/question-set.vectors.json`

**Interfaces:**
```ts
// marks.ts
export const zMarks: z.ZodType<string>;            // ^\d{1,4}(\.\d{1,2})?$
export const zPositiveMarks: z.ZodType<string>;    // > 0
export function parseMarks(s: string): bigint;      // hundredths
export function formatMarks(h: bigint): string;     // 2 decimals
export function percentOf(eff: bigint, total: bigint): string; // "90.00"; total 0 → "0.00"
// exam-ids.ts
export const EXAM_ID_NAMESPACE = 'a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54';
export function examResultId(examId: string, studentId: string): string;
export function examQuestionId(examId: string, bankQuestionId: string): string;
// numeric-answer.ts — exact rationals, never floats
export function normalizeNumeric(s: string): { num: bigint; den: bigint } | null;
export function numericEquals(given: string, accepted: string[]): boolean;
// question-set.ts
export interface SetQuestion { id: string; position: number; type: 'mcq' | 'numeric' | 'essay'; isBonus: boolean;
  difficulty: 'easy' | 'medium' | 'hard'; optionCount: number; optionsInImage: boolean }
export interface SetSettings { examId: string; questionsPerStudent: number | null; essaysPerStudent: number | null;
  shuffleQuestions: boolean; shuffleOptions: boolean; smartStudents: { studentId: string; hardCount: number | null }[];
  bonusStudentIds: string[] }
export interface StudentSet { questionIds: string[]; bonusIds: string[]; optionOrder: Record<string, number[]>; modelNumber: number }
export function studentQuestionSet(s: SetSettings, qs: SetQuestion[], studentId: string, attempt: number): StudentSet;
```
**Algorithm (implement exactly; Phase 3 Dart must match `question-set.vectors.json`):**
```
H(parts...)  = lowercase hex sha256 of parts joined by '|' (UTF-8)
seedKey      = attempt == 0 ? studentId : studentId + '#' + attempt
byPos(xs)    = xs sorted by position, then id
byKey(p, xs) = xs sorted by H(p, examId, seedKey, q.id) ascending (string compare)
auto   = byPos(non-bonus, type != essay);  essays = byPos(non-bonus, type == essay);  bonus = byPos(isBonus)
n      = questionsPerStudent in [1, len(auto)) ? questionsPerStudent : len(auto)
pool   = byKey('subset', auto)
if n == len(auto): selected = pool
else:
  hard = pool.filter(difficulty == hard); rest = pool.filter(difficulty != hard)
  smart = smartStudents.find(studentId)
  want  = smart ? (smart.hardCount > 0 ? smart.hardCount : floor(n / 5)) : 0;  want = min(want, n)
  take  = min(len(hard), want)
  selected = hard[0:take] ++ rest[0:n-take]; if len(selected) < n: selected ++= hard[take : take + n - len(selected)]
ordered = shuffleQuestions ? byKey('order', selected) : byPos(selected)
m       = essaysPerStudent != null and 0 <= essaysPerStudent < len(essays) ? essaysPerStudent : len(essays)
picked  = (m < len(essays) or shuffleQuestions) ? byKey('essays', essays)[0:m] : essays[0:m]
bonusIds = bonusStudentIds empty or contains studentId ? bonus ids : []
optionOrder[q] = q.type == mcq and shuffleOptions and not q.optionsInImage
                 ? [0..optionCount) sorted by H('options', examId, seedKey, q.id, i) : (omitted)
modelNumber = 100 + parseInt(H('model', examId, studentId)[0:8], 16) % 900
questionIds = ordered ++ picked
```
`normalizeNumeric` does the following:
- trims;
- maps Arabic-Indic `٠-٩` and Persian `۰-۹` digits to ASCII;
- maps `٫` and `,` to `.` and `−` to `-`;
- accepts `^-?\d+(\.\d+)?$` or `^-?\d+/\d+$` with a non-zero denominator;
- reduces the fraction by its gcd.

Anything else → `null`.

- [ ] **Step 1: Write the failing tests:**
  - `percentOf(900n, 1000n) === '90.00'`, `percentOf(200n, 300n) === '66.67'`, `percentOf(100n, 300n) === '33.33'`, `percentOf(0n, 0n) === '0.00'`. `zMarks.safeParse('10000').success === false`.
  - `examResultId(e, s)` is a stable v5 uuid, case-insensitive in both ids, and differs when ids are swapped.
  - `numericEquals('٧', ['7'])`, `numericEquals('14/2', ['7.0'])` and `numericEquals('-0,5', ['-1/2'])` are true. `numericEquals('7.01', ['7'])` and `numericEquals('7/0', ['7'])` are false. `normalizeNumeric('1e3') === null`.
  - Question set:
    - Same inputs → deep-equal output. Attempt 1 differs from attempt 0 for a 20-question pool with n = 5.
    - Pool of 10 (4 hard), n = 5:
      - A smart student with hardCount 3 gets exactly 3 hard questions.
      - A smart student with null gets 1 (`floor(5/5)`).
      - A non-smart student gets 0 hard questions.
      - With only 1 non-hard question, the set is topped up with hard questions to reach 5.
    - n ≥ pool → all questions for every student (no reservation).
    - Essays always come after auto questions. `essaysPerStudent 1` of 3 → exactly 1.
    - `optionsInImage` → no `optionOrder` entry.
    - Bonus questions appear only for listed students. An empty list means everyone.
    - Every case in `question-set.vectors.json` (≥ 12 cases, generated once from this implementation, reviewed by hand, and committed) matches.
- [ ] **Step 2:** Run `pnpm -C apps/api test -- exams` → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(exams): marks, exam ids, numeric answers, portable per-student question set`.

### Task 3: Grading derivation (pure)

**Files:**
- Create: `apps/api/src/exams/grading.ts`, `apps/api/src/exams/grading.spec.ts`

**Interfaces:**
```ts
export type ResultStatus = 'in_progress' | 'submitted' | 'timed_out' | 'blocked';
export interface Submission { id: string; source: 'online' | 'paper'; attempt: number; revision: number; status: ResultStatus;
  payloadHash: string; answers: AnswerIn[]; overrideScore: string | null }
export interface AnswerIn { questionId: string; selectedOption: number | null; numericAnswer: string | null;
  numericMarkedCorrect: boolean | null; textAnswer: string | null; photoIds: string[]; answeredAt: string | null }
export interface GradeEvent { id: string; questionId: string; marks: string; feedback: string | null; actorId: string; effectiveTs: Date }
export interface GradedQuestion { id: string; type: 'mcq' | 'numeric' | 'essay'; isBonus: boolean; marks: string;
  correctOptions: number[]; acceptedAnswers: string[]; cancelled: boolean }
export function pickSubmission(subs: Submission[]): Submission | null;
export function latestGrades(events: GradeEvent[]): Map<string, GradeEvent>;
export interface Derived { totalMarks: string; autoScore: string; essayScore: string; bonusEarned: string; score: string;
  bonus: string; effectiveScore: string; percentage: string; essaysTotal: number; essaysGraded: number;
  answers: AnswerOut[]; unknownAnswerIds: string[] }
export function deriveResult(set: StudentSet, questions: Map<string, GradedQuestion>, sub: Submission,
  grades: Map<string, GradeEvent>, manualBonus: string): Derived;
export function competitionRanks(rows: { id: string; percentage: string; rankable: boolean }[]): Map<string, number | null>;
```
**Algorithm (implement exactly):**
```
pickSubmission = max by (source == 'online' ? 1 : 0, attempt, revision, payloadHash) (string compare for the hash)
latestGrades   = per questionId, max by (effectiveTs, id)
deriveResult:
  inSet = set.questionIds ∪ set.bonusIds; answers for other ids → unknownAnswerIds (kept, ungraded)
  earned(q, a):
    q.cancelled                   → q.marks                               (everyone gets a cancelled question)
    mcq                           → a.selectedOption ∈ q.correctOptions ? q.marks : 0
    numeric                       → (a.numericMarkedCorrect ?? numericEquals(a.numericAnswer, q.acceptedAnswers)) ? q.marks : 0
    essay                         → grades[q.id]?.marks ?? 0               (min(marks, q.marks) is guaranteed at write)
  totalMarks  = Σ q.marks over set.questionIds (bonus excluded)
  autoScore   = Σ earned over non-essay set.questionIds;  essayScore = Σ earned over essay set.questionIds
  score       = sub.overrideScore ?? autoScore + essayScore
  bonusEarned = Σ earned over set.bonusIds;  bonus = bonusEarned + manualBonus
  effective   = clamp(score + bonus, 0, totalMarks);  percentage = percentOf(effective, totalMarks)
  essaysTotal = count of essay ids in set.questionIds (bonus essays included);  essaysGraded = those with a grade
  AnswerOut   = AnswerIn + { isCorrect: earned == q.marks && q.marks > 0, awardedMarks, feedback, gradedBy, gradedAt }
competitionRanks: rankable rows sorted by percentage desc; rank = 1 + count of rankable rows with a strictly
  greater percentage (1, 2, 2, 4); non-rankable → null
```

- [ ] **Step 1: Write the failing tests:**
  - **Review Focus 2 (pure):** S3, S3′ (same hash) and S2 (rev 2, `in_progress`) → the winner is S3 in all 6 permutations. Two rev-3 payloads with hashes `'aa…'` and `'bb…'` → `'bb…'` wins in either order. Attempt 1, rev 0 beats attempt 0, rev 9. An online submission beats a paper one.
  - **Review Focus 1 (pure):**
    - A(`5.00`, 10:00) and B(`7.00`, 10:05) → B in both orders.
    - Equal ts → the larger id wins.
    - `deriveResult` with that grade on a 10-mark essay plus 8 correct one-mark MCQs (total 18) → `score "15.00"`, `essayScore "7.00"`, `percentage "83.33"`.
  - **Scoring:**
    - An MCQ with `correctOptions [1,3]`: choosing 3 → correct, 2 → wrong.
    - A cancelled question → full marks for a blank answer.
    - Numeric `"٠٫٥"` against `["1/2"]` → correct. `numericMarkedCorrect false` overrides a matching answer.
    - Manual bonus `"3.00"` with score `"8.00"` of 10 → effective `"10.00"`, `bonus "3.00"`, `percentage "100.00"`.
    - `overrideScore "6.50"` → `score "6.50"`.
    - Answers to an unknown question id → listed in `unknownAnswerIds` and excluded from score.
  - `competitionRanks` with percentages `90, 80, 80, 70` and one non-rankable `95` → `1, 2, 2, 4, null`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(exams): order-independent submission pick, essay grades, score and rank derivation`.

### Task 4: Question bank (schema, commands, feed, images)

**Files:**
- Create: `apps/api/migrations/0024_question_bank.sql`, `apps/api/src/exams/{exams.module,question.commands,question.view,bank-images.controller}.ts`
- Modify: `apps/api/src/db/schema.ts`, `apps/api/src/app.module.ts`, `apps/api/src/audit/audit.service.ts` (every 2c action), `apps/api/src/permissions/{require-permission.decorator,permission.guard}.ts` (`@RequireAnyPermission`), `apps/api/src/sync/commands/entity-delete.command.ts` (`question` deleter), `apps/api/test/db/migrate.e2e-spec.ts`
- Test: `apps/api/test/exams/question-bank.e2e-spec.ts`, `apps/api/test/auth/permission-guard-any.e2e-spec.ts`

**Interfaces:**
- **DDL `question_bank`** (synced; grants `SELECT, INSERT, UPDATE`):
  - Taxonomy: `id uuid PK`, `tenant_id`, `UNIQUE (tenant_id, id)`, `subject text NOT NULL`, `stage`/`grade_year`/`term` with the `lessons` CHECKs, `lesson_id uuid NULL` with `FOREIGN KEY (tenant_id, lesson_id) REFERENCES lessons (tenant_id, id) ON DELETE SET NULL (lesson_id)` (PG ≥ 15 column-list form, so a lesson delete keeps `tenant_id`).
  - Content: `type text CHECK (type IN ('mcq','numeric','essay'))`, `text text`, `text_ar text`, `image_id uuid`, `option_count smallint`, `options jsonb`, `options_ar jsonb`, `options_in_image boolean NOT NULL DEFAULT false`, `correct_options jsonb`, `accepted_answers jsonb`, `explanation text`, `explanation_image_id uuid`.
  - Metadata: `difficulty text CHECK (difficulty IN ('easy','medium','hard'))`, `tags jsonb NOT NULL DEFAULT '[]'`, `default_marks numeric(7,2) NOT NULL DEFAULT 1 CHECK (default_marks > 0)`, `times_used int NOT NULL DEFAULT 0`, `deleted_at`, `created_at`, `updated_at`.
  - Type coherence CHECKs:
    - `(type = 'mcq') = (option_count IS NOT NULL AND correct_options IS NOT NULL)`
    - `(type = 'numeric') = (accepted_answers IS NOT NULL)`
    - `jsonb_typeof` array checks
    - `coalesce(text, text_ar, image_id::text) IS NOT NULL`
  - Index `(tenant_id, subject, stage, grade_year)`.
- `question.create {id, subject, stage, gradeYear?, term?, lessonId?, type, text?, textAr?, imageId?, optionCount?, options?, optionsAr?, optionsInImage?, correctOptions?, acceptedAnswers?, explanation?, explanationImageId?, difficulty, tags?, defaultMarks?}`:
  - Coherence is validated in zod (limits in Global Constraints).
  - `lessonId` goes through `resolveLessonId` (P2a-R15). An unknown lesson → `not_found`.
  - An existing id → `already_exists`. Audit `question.created`.
- `question.patch {id, fields}`: the merged row is re-validated with the same refine. Audit `question.patched` with before/after.
- `entity.delete {entity:'question', id}` → sets `deleted_at`. Idempotent. Exam snapshots are unaffected.
- View `questionView`: `{id, subject, stage, gradeYear, term, lessonId, type, text, textAr, imageId, optionCount, options, optionsAr, optionsInImage, correctOptions, acceptedAnswers, explanation, explanationImageId, difficulty, tags, defaultMarks, timesUsed, deletedAt, updatedAt}`. Feed `question_bank` requires `create_exams`.
- `POST /question-bank/image-upload-urls {items: [{imageId, contentType, bytes}] 1..50}` → `200 {items: [{imageId, url, expiresAt, headers}]}`.
- `POST /question-bank/image-read-urls {imageIds: uuid[] 1..300}` → `200 {items: [{imageId, url, expiresAt}]}`.
- Both bank-image routes use `@RequirePermission(CreateExams)`.
- `@RequireAnyPermission(...perms)` (new metadata `ANY_PERMISSIONS`): the guard passes the owner or anyone holding ≥ 1 of the listed permissions. Combined with `@RequirePermission` on the same target, both must hold.

- [ ] **Step 1: Write the failing tests:**
  - Catalog: `APP_GRANTS.question_bank = ['SELECT','INSERT','UPDATE']`. The RLS, composite-FK and feed-trigger catalog tests pass. Inserting a tenant-A question with a tenant-B `lesson_id` → `23503`. Deleting the lesson sets `lesson_id` null and leaves `tenant_id` intact.
  - Commands:
    - MCQ with `optionCount 4`, `correctOptions [1,3]` → applied, and the feed row carries `correctOptions [1,3]`.
    - `correctOptions [4]` → `validation_failed`. `options` of length 3 with `optionCount 4` → `validation_failed`.
    - Numeric `acceptedAnswers ['1e3']` → `validation_failed`. An essay with `options` → `validation_failed`.
    - No text and no image → `validation_failed`.
    - A tenant-B `lessonId` → `not_found`. A lesson alias id resolves to the canonical lesson.
    - A patch changing `type` to `numeric` without `acceptedAnswers` → `validation_failed`.
  - Feed: the owner gets `question_bank`. An assistant (preset, which has `view_exams` but not `create_exams`) does not.
  - Images:
    - Upload URL `bytes 2_097_153` → 400. `contentType 'image/gif'` → 400.
    - A key built for tenant A contains `t/<A>/qbank/<imageId>`.
    - An assistant → 403.
  - `permission-guard-any`: a test controller with `@RequireAnyPermission(RunExams, CreateExams)` returns 200 for a holder of either permission, 403 for neither, and 200 for the owner.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run full e2e → PASS. Commit `feat(exams): question bank commands, feed, signed bank-image URLs`.

### Task 5: Exams, exam questions off the feed, question files

**Files:**
- Create: `apps/api/migrations/0025_exams.sql`, `apps/api/src/exams/{exam.commands,exam.view,exam-files.service,exam-files.controller}.ts`, `apps/api/test/support/exams.ts` (`seedQuestions(app, token, specs) → ids`, `seedExam(app, token, {groupId, questions, …}) → examId`, `feedAll(app, token)`)
- Modify: `apps/api/src/sync/commands/entity-delete.command.ts` (`exam` deleter), `apps/api/test/db/migrate.e2e-spec.ts` (`NOT_SYNCED += exam_questions`)
- Test: `apps/api/test/exams/exams.e2e-spec.ts`, `apps/api/test/exams/question-leak.e2e-spec.ts`

**Interfaces:**
- **DDL `exams`** (synced; grants `SELECT, INSERT, UPDATE`):
  - Basics: `id`, `tenant_id`, `group_id uuid NOT NULL` (composite FK groups), `kind text CHECK (kind IN ('online','paper'))`, `title text CHECK (char_length 1..200)`, `subject text`, `term text NULL`, `exam_date date NOT NULL`, `duration_minutes int CHECK (1..600)`.
  - Settings:
    - flags: `shuffle_questions bool`, `shuffle_options bool`, `allow_back bool DEFAULT true`;
    - counts: `questions_per_student int NULL CHECK (> 0)`, `essays_per_student int NULL CHECK (>= 0)`;
    - student lists (jsonb): `participant_student_ids jsonb DEFAULT '[]'`, `smart_students jsonb DEFAULT '[]'`, `bonus_student_ids jsonb DEFAULT '[]'`, `show_wrong_answers_student_ids jsonb DEFAULT '[]'`, `essay_graders jsonb DEFAULT '[]'`.
  - Lifecycle: `status text CHECK (status IN ('draft','ready','running','paused','finished','deleted')) DEFAULT 'draft'`.
  - Question summary (cache written by `set_questions`/`regrade`): `questions_hash text NULL`, `essays_hash text NULL`, `question_count int`, `essay_count int`, `bonus_count int`, `marks_pool numeric(7,2)`.
  - Timestamps; `UNIQUE (tenant_id, id)`.
- **DDL `exam_questions`** (**not synced**; grants CRUD):
  - `id uuid PK` (= `examQuestionId`), `tenant_id`, `exam_id` (composite FK exams), `bank_question_id uuid NULL`, `position int`, `type`, `is_bonus bool`, `marks numeric(7,2) CHECK (> 0)`, `difficulty`, `content jsonb NOT NULL` (text, textAr, imageId, optionCount, options, optionsAr, optionsInImage, explanation, explanationImageId), `correct_options jsonb`, `accepted_answers jsonb`, `cancelled bool DEFAULT false`, `UNIQUE (tenant_id, exam_id, position)`.
- `exam.create {id, kind, groupId, title, subject, term?, examDate, durationMinutes, settings?}` with `settings = {shuffleQuestions?, shuffleOptions?, allowBack?, questionsPerStudent?, essaysPerStudent?, participantStudentIds?, smartStudents?, bonusStudentIds?, showWrongAnswersStudentIds?, essayGraders?: {staffId, questionIds}[]}`.
  - Every student id must be a non-deleted student of the tenant (else `not_found`).
  - Every `staffId` must be an active membership of the tenant (else `not_found`).
  - The group must be of the tenant and not `deleted`.
- `exam.patch {id, fields}`:
  - When `status ∉ {draft, ready}`, a change to any of `kind`, `questionsPerStudent`, `essaysPerStudent`, `smartStudents`, `bonusStudentIds`, `shuffleQuestions` or `shuffleOptions` → `exam_locked`.
  - Other fields (participants, graders, show-wrong list, title, date, duration) may always change.
- `exam.set_questions {examId, questions: [{bankQuestionId, marks?: PositiveMarks, bonus?: boolean}] 0..300}`:
  - Requires `status ∈ {draft, ready}`, else `exam_locked`.
  - Snapshots each non-deleted bank question of the tenant (else `not_found`) into `exam_questions`, replacing the previous set. `marks` defaults to `default_marks`.
  - Recomputes the cached counts and the hashes `questions_hash = sha256(canonicalJson(questionsFile))` and `essays_hash`. Increments `times_used`.
  - Audit `exam.questions_set` records ids and the hash, never content.
- `exam.set_status {examId, status}` with allowed transitions:
  - `draft↔ready`
  - `ready→running`
  - `running↔paused`
  - `running|paused→finished`
  - `finished→running`
  - `paper: ready→finished`

  Same status → applied with no write. Any other transition → `invalid_transition`. Audit `exam.status_changed`.
- `entity.delete {entity:'exam', id}` → `status 'deleted'`, then the results' `family_visible` is recomputed (Task 6 service).
- View `examView`: every `exams` column camelCased except `tenant_id`. It never reads `exam_questions`. Feed `exams` requires `view_exams`.
- `ExamFilesService.file(trx, tenantId, examId, set: 'questions'|'essays')` → `{key, body, sha256}`:
  - Builds `{examId, set, hash, questions:[{id, position, type, isBonus, marks, difficulty, ...content, correctOptions, acceptedAnswers, cancelled}]}`. The essays set keeps only `type 'essay'` and omits keys.
  - The stored hash must equal the built one (an assertion).
- Routes:
  - `GET /exams/:id/questions-url` (`@RequireAnyPermission(RunExams, CreateExams)`) and `GET /exams/:id/essays-url` (`@RequireAnyPermission(GradeExams, RunExams, CreateExams)`) → `200 {url, expiresAt, hash, bytes}`, using `ensure` (content-addressed: same content, same key).
  - A caller whose only matching permission is `grade_exams` gets `403 forbidden` on `essays-url` while the exam is not `finished`.
  - No questions → `404 not_found`. An unknown or cross-tenant exam → `404 not_found`.
  - `POST /exams/:id/image-urls?set=questions|essays {imageIds ≤ 300}` → URLs only for image ids referenced by that set's file, with the others listed in `unknown`. It has the same audience rules as the matching file route.

- [ ] **Step 1: Write the failing tests:**
  - Catalog: grants are `exams: SELECT/INSERT/UPDATE` and `exam_questions: CRUD`, and `exam_questions` is in `NOT_SYNCED`. A trigger query confirms `exam_questions` has no `record_sync_change` trigger.
  - Commands:
    - `exam.create` with a tenant-B participant → `not_found`. With an assistant's staff id in `essayGraders` → applied.
    - `set_questions` with 3 bank questions → `questionCount 3`, `marksPool "3.00"`, and a 64-hex `questionsHash`. Re-setting the same list → same hash, and no seq beyond the exam row's unchanged `updated_at` (R9: read the head first).
    - The transition `draft→running` → `invalid_transition`.
    - After `ready→running`: `set_questions` → `exam_locked`, `patch {questionsPerStudent: 2}` → `exam_locked`, and `patch {participantStudentIds}` → applied.
  - **Review Focus 3 (feed and routes):**
    - The sentinel scenario as stated: `JSON.stringify` of the whole owner feed has no `SENTINEL-STEM-7f3a` outside `question_bank` rows, and the `exams` entity has no `correctOptions`/`acceptedAnswers` key.
    - `select count(*) from sync_changes where entity = 'exam_questions'` → `0`.
    - `questions-url`: `MemoryObjectStore.fetch` of the URL returns a JSON body whose `hash` equals the feed's `questionsHash` and which contains the sentinel.
    - A tenant-B exam id → 404, with a body byte-identical to a random uuid's.
    - A `grade_exams`-only staff member: `questions-url` → 403. `essays-url` → 403 while `running`, 200 after `finished`, and the body has no MCQ.
    - The assistant preset (`view_exams` only) → 403 on both routes.
    - `image-urls?set=essays` for an MCQ's image id → that id is in `unknown`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(exams): exams with lifecycle; questions only via content-addressed signed files`.

### Task 6: Results ledger, recompute, rank, `exam_result.submit`

**Files:**
- Create: `apps/api/migrations/0026_exam_results.sql`, `apps/api/src/exams/{exam-results.service,result.view,result.commands}.ts`
- Modify: `apps/api/test/db/migrate.e2e-spec.ts` (`NOT_SYNCED += exam_result_submissions, essay_grade_events`, plus append-only tests)
- Test: `apps/api/test/exams/results-db.e2e-spec.ts`, `apps/api/test/exams/submit.e2e-spec.ts`

**Interfaces:**
- **DDL `exam_results`** (synced; grants `SELECT, INSERT, UPDATE`):
  - Keys: `id uuid PK` (= `examResultId`), `exam_id`, `student_id` (composite FKs to exams and students), `UNIQUE (tenant_id, exam_id, student_id)`, `UNIQUE (tenant_id, id)`, indexes `(tenant_id, exam_id)` and `(tenant_id, student_id)` (the latter for 2e family reads).
  - Winner: `source text CHECK (source IN ('online','paper'))`, `attempt int`, `revision int`, `status text CHECK (status IN ('in_progress','submitted','timed_out','blocked'))`, `winning_submission_id uuid`, `answers jsonb NOT NULL DEFAULT '[]'`, `unknown_answer_ids jsonb DEFAULT '[]'`, `started_at`, `submitted_at`, `time_taken_seconds int`.
  - Integrity: `blocked_reason text`, `tab_switches jsonb DEFAULT '[]'`, `tab_switch_count int DEFAULT 0`, `off_roster bool DEFAULT false`.
  - Marks: `total_marks`, `auto_score`, `essay_score`, `score`, `bonus_earned`, `manual_bonus` (default 0), `bonus`, `effective_score` (all `numeric(7,2)`), `percentage numeric(5,2)`, `rank int NULL`.
  - Essays: `essay_state text CHECK (essay_state IN ('none','pending','approved'))`, `essays_total int`, `essays_graded int`.
  - Approval: `approved_submission_id uuid`, `approved_by uuid REFERENCES staff_users(id)`, `approved_at`.
  - Family visibility: `family_visible bool NOT NULL DEFAULT false`, `family_visible_at timestamptz` (first time visible; the 2d notification hook point). A CHECK ensures `family_visible` implies `family_visible_at IS NOT NULL`.
- **DDL `exam_result_submissions`** (**not synced**; grants `SELECT, INSERT` only):
  - `id uuid PK` (= commandId), `result_id` (composite FK), `source`, `attempt`, `revision`, `status`, `payload jsonb`, `payload_hash text CHECK (~ '^[0-9a-f]{64}$')`, `client_ts`, `received_at`, `actor_id`, `UNIQUE (tenant_id, result_id, payload_hash)`.
- **DDL `essay_grade_events`** (**not synced**; grants `SELECT, INSERT` only):
  - `id uuid PK` (= commandId), `result_id` (composite FK), `question_id uuid`, `marks numeric(7,2) CHECK (>= 0)`, `feedback text`, `client_ts`, `effective_ts`, `received_at`, `actor_id`, index `(tenant_id, result_id)`.
- `ExamResults` (injectable):
  - `recompute(trx, tenantId, resultId, actor: AuditActor, reason: string): Promise<{ before: GradeSnapshot; after: GradeSnapshot }>`:
    - Loads the exam, its `exam_questions`, the submissions, the grade events and `manual_bonus`.
    - Steps: `pickSubmission`, then `studentQuestionSet(…, attempt)`, then `deriveResult`.
    - `essay_state` = `essays_total = 0` ? `none` : `approved_submission_id = winner.id` ? `approved` : `pending`.
    - `family_visible` = `status ∈ {submitted, timed_out}` ∧ `essay_state ≠ pending` ∧ `exam.status ≠ deleted`. Sets `family_visible_at` the first time it becomes visible.
    - An unchanged derivation writes the same values, so there is no seq bump.
  - `rerank(trx, tenantId, examId): Promise<string[]>`: one `UPDATE … FROM (rank() over …)` that touches only rows whose rank `IS DISTINCT FROM` the new one. Rankable = `status ∈ {submitted, timed_out}` ∧ `essay_state ≠ pending`. Returns the changed ids.
  - `recomputeExam(trx, tenantId, examId, actor, reason)` = recompute every result, then `rerank`. Returns the changed `{studentId, before, after}`.
  - `GradeSnapshot = {score, bonus, effectiveScore, totalMarks, percentage, rank, essayState}`.
- `exam_result.submit {examId, studentId, attempt: int 0..20, revision: int 0..1_000_000, status, answers: AnswerIn[], startedAt, submittedAt?, timeTakenSeconds?: 0..86400, blockedReason?: string ≤ 300, tabSwitches?: {ts, event: 'hidden'|'visible'}[]}` (`run_exams`):
  - Exam and student lookups include soft-deleted rows. An unknown or cross-tenant id → `not_found`.
  - Creates the result row on first use with `INSERT … ON CONFLICT (tenant_id, exam_id, student_id) DO NOTHING`. `off_roster` = the student is in neither the participants nor the group.
  - Inserts the submission with `ON CONFLICT (tenant_id, result_id, payload_hash) DO NOTHING`. If nothing is inserted → `applied {data: {duplicate: true}}` with no further writes.
  - Otherwise: `recompute`, then `rerank`. When another stored submission has the same `(source, attempt, revision)` but a different hash, audit `exam_result.divergent_submission`. Audit `exam_result.submitted`.
  - Result: `{entityId: resultId, data: {status, score, totalMarks, percentage, essayState}}`.
- View `resultView`: `{id, examId, studentId, source, attempt, revision, status, answers, unknownAnswerIds, startedAt, submittedAt, timeTakenSeconds, blockedReason, tabSwitches, tabSwitchCount, offRoster, totalMarks, autoScore, essayScore, score, bonusEarned, manualBonus, bonus, effectiveScore, percentage, rank, essayState, essaysTotal, essaysGraded, approvedBy, approvedAt, familyVisible, familyVisibleAt, updatedAt}`. Feed `exam_results` requires `view_results`.

- [ ] **Step 1: Write the failing tests:**
  - Catalog: grants; `NOT_SYNCED`. As the app role, `update`/`delete` on `exam_result_submissions` and on `essay_grade_events` → `42501`.
  - `results-db`: a direct `recompute` twice → the second adds no seq. `rerank` with ranks unchanged → returns `[]` and adds no seq.
  - **Review Focus 2 (commands):** the scenario as stated, with a 10-MCQ exam. The final row is `status 'submitted'` with the rev-3 score. The second S3 → `data.duplicate true`, and `last_seq` is unchanged. The submission count is 2 (S3 and S2), and replaying all three batches → `replayed`. A divergent rev 3 → exactly one `exam_result.divergent_submission` audit.
  - Scoring end to end: answering 7 of 10 correct → `score "7.00"`, `percentage "70.00"`, `rank 1`. A second student with `"9.00"` → ranks 2 and 1, and the first student's row gets a new seq (rank changed).
  - `blocked` with `blockedReason 'left_app'` and 3 `hidden` tab switches → `tabSwitchCount 3`, `rank null`, `familyVisible false`.
  - Random selection: `questionsPerStudent 5` of 10 → `totalMarks "5.00"`. Answers to a question outside the student's set → `unknownAnswerIds` holds that id.
  - Never refuse student work:
    - an exam in `draft` → applied;
    - a soft-deleted exam → applied, `familyVisible false`;
    - owner SQL sets `tenants.status='suspended'` → applied;
    - an off-roster student of the tenant → applied with `offRoster true`.
  - Rejections:
    - a tenant-B student → `not_found`, byte-identical to a random uuid;
    - `attempt 21` → `validation_failed`;
    - a role without `run_exams` → `forbidden`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run full e2e → PASS. Commit `feat(exams): result submission ledger, server-side scoring and ranking`.

### Task 7: Essay grading, approval gating, bonus, answer photos

**Files:**
- Create: `apps/api/src/exams/{essay.commands,answer-photos.controller,exam-family-reads.service}.ts`
- Test: `apps/api/test/exams/essays.e2e-spec.ts`, `apps/api/test/exams/answer-photos.e2e-spec.ts`

**Interfaces:**
- `essay.grade {examId, studentId, questionId, marks: Marks, feedback?: string ≤ 1000}` (`grade_exams`):
  - A missing result → `result_not_found`.
  - The question must be a non-bonus or bonus `essay` of the exam (else `not_an_essay`), and `marks ≤ question.marks` (else `marks_exceed_question`).
  - Inserts an event with `id = commandId` and the clamped `effective_ts`, then `recompute`, then `rerank`.
  - Audit `essay.graded`. If the result was `approved` and its snapshot changed, also `exam_result.grade_changed` (before/after).
  - Grading is open to any `grade_exams` holder: `essayGraders` is a work list, not a lock (see Decisions).
- `exam_result.approve {examId, studentIds: uuid[] 1..200}` (`create_exams`):
  - Per student, the outcome is one of:
    - `essays_graded = essays_total` → sets `approved_submission_id = winning_submission_id`, `approved_by`, `approved_at`, then `recompute`;
    - otherwise → `data.skipped[] = {studentId, code: 'essays_ungraded'}`;
    - no result → `{studentId, code: 'result_not_found'}`.
  - Then `rerank` once. Audit `exam_result.approved` per approved student.
- `exam_result.set_bonus {examId, studentId, bonus: Marks}` (`grade_exams`) → sets `manual_bonus`, then `recompute`, then `rerank`. Audit `exam_result.bonus_set` (before/after).
- `POST /exams/:id/answer-photos/upload-urls {photos: [{studentId, photoId, contentType, bytes}] 1..50}` (`@RequireAnyPermission(RunExams, GradeExams)`) → `200 {items: [{photoId, url, expiresAt, headers}]}`. The student must be of the tenant (else 404). Size and type follow Global Constraints.
- `POST /exams/:id/answer-photos/read-urls {items: [{studentId, photoId}] 1..200}` (`@RequireAnyPermission(GradeExams, ViewResults)`) → URLs only for photo ids present in that student's result `answers[].photoIds`, with the others in `unknown`.
- `ExamFamilyReads` is the single gate Phase 2e routes must call. It has no route in 2c.
  - `resultsForStudent(trx, tenantId, studentId): Promise<ResultView[]>` returns only `family_visible` rows.
  - `answerPhotoUrls(trx, tenantId, studentId, examId, audience: 'family')` throws `apiError(404,'not_found')` unless the result is `family_visible`.

- [ ] **Step 1: Write the failing tests:**
  - **Review Focus 1 (commands):** the scenario as stated, with batches from two staff tokens (owner = A, a `grade_exams` assistant = B) and explicit `clientTs`. Run it in both arrival orders on two fresh exams; the `answers` jsonb is identical. Replaying → `replayed`, with the event count and `last_seq` unchanged. `"9.00"` on a 6-mark essay → `marks_exceed_question`. Grading an MCQ id → `not_an_essay`.
  - **Review Focus 5:** the scenario as stated (8 one-mark MCQs all correct, 2 essays of 6 marks).
    - Grades `4.00` and `5.00` keep `essayState 'pending'` and `familyVisible false`.
    - `approve` → `essayState 'approved'`, `score "17.00"`, `percentage "85.00"`, `familyVisible true`.
    - Re-grading the `5.00` essay to `6.00` → `score "18.00"` and one `exam_result.grade_changed` audit with `before.score "17.00"` and `after.score "18.00"`.
    - An attempt-1 submission → `pending`, hidden, with `familyVisibleAt` unchanged.
    - The skipped-approval case.
    - Off-tenant: approving tenant B's student → `skipped` with `result_not_found`.
  - `set_bonus "3.00"` → effective capped at the total. A role without `grade_exams` → `forbidden`.
  - Answer photos:
    - Upload `bytes 5_242_881` → 400. Upload as the assistant preset → 403.
    - Read for a photo id not in the answers → in `unknown`.
    - A `view_results` holder → 200.
    - Fake-store PUT with the returned headers → 200, then a GET through the read URL → the same bytes.
    - `ExamFamilyReads.answerPhotoUrls` before approval → `not_found`. After approval → a URL.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(exams): essay grade ledger, approval gating for families, bonus, answer photos`.

### Task 8: Paper exams

**Files:**
- Modify: `apps/api/src/exams/result.commands.ts`
- Test: `apps/api/test/exams/paper.e2e-spec.ts`

**Interfaces:**
- `exam_result.record_paper {examId, studentId, answers: [{questionId, selectedOption?: int 0..5 | null, numericMarkedCorrect?: boolean}] ≤ 300, overrideScore?: Marks}` (`grade_exams`):
  - The winner stored for the result has `source 'online'` → `result_is_online`. A paper sheet must never overwrite a student's online work (Badawy `PaperSheetOverOnlineResultException`).
  - `overrideScore` when the student's set contains an essay → `typed_score_with_essays`.
  - Stored as a submission with `source 'paper'`, `attempt 0`, `revision = 1 + max(paper revision of this result)` (last arrival wins among paper entries), and `status 'submitted'`. Then `recompute` and `rerank`.
  - Essay marks on paper go through `essay.grade`. Audit `exam_result.paper_recorded`.
- Works for `kind 'paper'` and `kind 'online'` exams alike. `selectedOption` uses the exam's original (unshuffled) option order; the device maps printed positions back using `optionOrder`.

- [ ] **Step 1: Write the failing tests:**
  - A paper exam with 5 one-mark MCQs and 1 numeric. Recording 4 correct MCQs and `numericMarkedCorrect true` → `score "5.00"` of `"6.00"`, `percentage "83.33"`, `source 'paper'`, `familyVisible true` (no essays).
  - Re-recording with 3 correct → `"4.00"` (last arrival wins), and two submissions are stored.
  - `overrideScore "5.50"` → `score "5.50"`. On an exam with an essay → `typed_score_with_essays`.
  - After an online `exam_result.submit` for the same student → `result_is_online`. The online result is unchanged (same seq).
  - An online submit arriving **after** a paper entry → applied; the online submission wins.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(exams): paper exam result entry`.

### Task 9: Regrade (answer-key fix, cancelled question)

**Files:**
- Modify: `apps/api/src/exams/exam.commands.ts`
- Test: `apps/api/test/exams/regrade.e2e-spec.ts`

**Interfaces:**
- `exam.regrade {examId, questionId, action: 'set_key' | 'cancel' | 'restore', correctOptions?: int[], acceptedAnswers?: string[]}` (`create_exams`):
  - Allowed in any status except `deleted`.
  - `set_key` requires exactly one of `correctOptions` (MCQ, same rules as the bank) or `acceptedAnswers` (numeric); a mismatch → `validation_failed`. An essay → `validation_failed`.
  - `cancel`/`restore` toggles `cancelled`.
  - Updates `exam_questions`, then recomputes `questions_hash`/`essays_hash` (the device refetches).
  - Then `ExamResults.recomputeExam`, then one `exam.regraded` audit `{questionId, action, changes: [{studentId, before, after}]}` listing only changed results.
  - An identical regrade changes nothing: no hash change, no seq, and the audit `changes: []` is not written.

- [ ] **Step 1: Write the failing tests:**
  - **Review Focus 4** exactly as stated, including the exact percentages, the ranks, the count of three feed rows (R9: read the head first and count the `exam_results` entries after it), the no-op repeat, and `set_bonus` lifting B to rank 1 with `"100.00"`.
  - An approved mixed result whose MCQ is cancelled stays `approved` and `familyVisible`, and gets an `exam_result.grade_changed` audit.
  - `questionsHash` changes after `set_key`, and the `questions-url` file shows the new `correctOptions`.
  - A role with `grade_exams` only → `forbidden`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(exams): regrade with percentage and rank recomputation`.

### Task 10: Per-tenant LAN exam secret

**Files:**
- Create: `apps/api/migrations/0027_exam_lan_secrets.sql`, `apps/api/src/exams/{lan-secret.service,lan-secret.controller,lan-proof}.ts`, `apps/api/src/exams/lan-proof.spec.ts`
- Modify: `apps/api/test/db/migrate.e2e-spec.ts` (`NOT_SYNCED += exam_lan_secrets`)
- Test: `apps/api/test/exams/lan-secret.e2e-spec.ts`

**Interfaces:**
- **DDL `exam_lan_secrets`** (not synced; grants `SELECT, INSERT, UPDATE`; RLS): `tenant_id`, `version int CHECK (version >= 1)`, `secret_enc text NOT NULL`, `created_at`, `retired_at timestamptz NULL`, `PRIMARY KEY (tenant_id, version)`, plus a partial unique index `(tenant_id) WHERE retired_at IS NULL`.
- `signLanProof(secretB64url: string, version: number, nonce: string): string` returns the hex HMAC of the Global Constraints message. It is a reference implementation: the API never verifies proofs; the teacher's LAN server does.
- `GET /exams/lan-secret` (`run_exams`):
  - Inside `withTenant`, it lazily creates version 1 (`INSERT … ON CONFLICT DO NOTHING`, then re-select).
  - Returns `200 {current: {version, secret}, previous: {version, secret, validUntil} | null}`.
  - `previous` is the latest retired version with `retired_at + 24 h > now`.
  - Cache headers: `Cache-Control: no-store`.
- `POST /exams/lan-secret/rotate` (`manage_settings`) → retires the current version and inserts `version + 1` in one transaction, locking the current row `FOR UPDATE`. Audit `exam_lan_secret.rotated {fromVersion, toVersion}` (never the secret). Returns the same shape as the GET.
- 2e note (no route now): the student-code family scope will call `LanSecretService.forTenant(tenantId)`, the same function.

- [ ] **Step 1: Write the failing tests:**
  - `lan-proof.spec.ts`: a fixed vector. For secret `AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8` (bytes 0..31), version 1 and nonce `n-123`, the expected hex is computed once with `openssl dgst -sha256 -hmac` and committed in the spec. Phase 3 Dart uses the same vector.
  - e2e:
    - Two concurrent first GETs → the same `{version: 1, secret}`, and one row.
    - The secret is 43 base64url chars. `secret_enc` in the DB does not contain it.
    - Tenant A and tenant B get different secrets.
    - Rotate → `current.version 2` with a new secret, and `previous.version 1` with the old secret and `validUntil` = rotation + 24 h.
    - With the clock at +24 h + 1 s (`CLOCK` override) → `previous null`.
    - Two concurrent rotates → versions 2 and 3, never a 500.
    - Audit data contains no secret.
    - The assistant preset → 403 on GET. A supervisor without `manage_settings` → 403 on rotate.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(exams): per-tenant rotatable LAN exam HMAC secret`.

### Task 11: Results summary, protocol doc, drift guard

**Files:**
- Create: `apps/api/src/exams/results-summary.controller.ts`, `apps/api/test/exams/summary.e2e-spec.ts`
- Modify: `docs/SYNC_PROTOCOL.md`, `apps/api/test/sync/protocol-doc.e2e-spec.ts` (no logic change; it must pass), `deploy/smoke.sh` (one `exam.create`, plus `questions-url` returning 404 for an exam with no questions)

**Interfaces:**
- `GET /exams/:id/results/summary` (`view_results`) → `200` with:
  - Counts: `{examId, participants, absent, inProgress, submitted, timedOut, blocked, pendingEssays}`.
  - Statistics: `average`, `highest`, `lowest` (percentages over rankable results; `null` when there are none).
  - Ranking: `ranking: [{studentId, rank, effectiveScore, totalMarks, percentage, status, essayState, offRoster}]`.
- The ranking is sorted by rank (nulls last), then `studentId`.
- `participants` = the participant list or, when it is empty, the group's active non-deleted students. `absent` = participants with no result.
- `average` is half-up to 0.01 on hundredths (bigint).
- Unknown or cross-tenant → 404.
- `SYNC_PROTOCOL.md`:
  - Commands and entities: a `### \`<type>\`` section with a `Permission:` line for each of the 12 new commands, plus the 2 new `entity.delete` kinds; three rows in "Feed entities".
  - A new "Exams" section covering:
    - the natural ids and namespace (verbatim);
    - the question-set algorithm and the vectors file path;
    - the questions/essays file shape, hash and refetch rule (`questionsHash` changed);
    - signed URL TTLs, limits and headers;
    - submission `attempt`/`revision` rules (the LAN server increments `revision` per snapshot of a student, starting at 0; a new attempt starts at revision 0);
    - the duplicate result;
    - essay grade ordering by `clientTs` with the clamp;
    - approval and `familyVisible`;
    - the paper rules;
    - regrade;
    - the LAN proof message and grace window;
    - the new rejection codes;
    - "never refuse student work".

- [ ] **Step 1: Write the failing tests:**
  - A group of 4 participants. Results:
    - A `submitted` 90.00
    - B `submitted` 80.00
    - C `blocked`
    - an off-roster D `submitted` 70.00
  
  Expected: `participants 4`, `absent 1`, `submitted 3`, `blocked 1`, `average "80.00"`, `highest "90.00"`, `lowest "70.00"`, ranking order A, B, D, C with C `rank null`.
  - An assistant without `view_results` → 403. A tenant-B exam → 404.
  - Drift test: every new command, `entity.delete` kind and feed entity is documented with its matching permission. No new after-apply hooks, so the "Side effect:" set is unchanged.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement and write the doc. **Step 4:** Run full `pnpm -C apps/api lint typecheck test test:e2e` → PASS. Commit `feat(exams): results summary; docs(sync): exams protocol`.

---

## Phase 2c exit criteria
- CI green, with the S3 contract test running against a MinIO service in CI.
- Review Focus tests pass three runs in a row.
- `exam_questions`, `exam_result_submissions`, `essay_grade_events` and `exam_lan_secrets` have no change-feed trigger. The two ledgers have no UPDATE/DELETE grant (catalog tests).
- `grep -rn "parseFloat\|Number(" apps/api/src/exams` returns nothing that touches marks or percentages (reviewer check).
- `question-set.vectors.json` and the LAN proof vector are committed and referenced from `SYNC_PROTOCOL.md`.
- `docs/SYNC_PROTOCOL.md` matches the registries. Staging smoke is extended.

## Decisions made in this plan
- **Exam questions live in an unsynced `exam_questions` table and reach devices only as content-addressed JSON objects (`questions-<sha256>.json`) via 300 s signed GETs.** The object is written lazily on the first URL request. There is no object-store write inside a DB transaction, so no orphan or rollback mismatch, and the same content gets the same key. The feed carries only `questionsHash`, which tells devices when to refetch.
- **The question bank is in the feed, but only for `create_exams`.** Badawy also synced the bank and kept only exam snapshots off it (BL-14). Authors need it offline, and view-only staff never receive it.
- **Graders get an essays-only file, and only once the exam is `finished`, unless they can also run or create exams.** This is Badawy's `essays.json` rule. A grader's phone never holds MCQ keys or an in-progress exam.
- **Per-student selection uses SHA-256 sort keys, not a seeded PRNG.** Dart `Random` and JS have no common PRNG. Hash sorting is trivially portable and pinned by a committed vector file. Badawy's selection rules (smart hard quota, `floor(n/5)` default, top-up, essays last, options in image never shuffled) are kept as is.
- **A result is derived from an append-only submission ledger.** The winner = max(online > paper, attempt, revision, payloadHash). A flaky relay's duplicate or stale snapshot can never regress a result. Identical payloads dedupe on `payload_hash`, and divergent same-revision payloads resolve deterministically and are audited.
- **The LAN server stamps `revision`, not the API.** One exam session has one server, which is the only clock that knows snapshot order. Arrival order would let a stale relay win.
- **Essay grades are a ledger. The latest `clientTs` wins per (result, question), with the money clamp and the event id as tie-break.** This is Badawy's `record_essay_grade` rule made order-independent. Two offline graders converge.
- **The grader split (`essayGraders`) is a work list, not a lock.** Refusing a grade from a non-assigned grader would lose offline work. `gradedBy` keeps who did it.
- **Approval belongs to `create_exams` and is bound to the winning submission.** Approval releases results to families, so not every grader may do it. A new winning attempt returns the result to `pending`, so families never see a grade for answers nobody approved.
- **`family_visible`/`family_visible_at` are stored now, and `ExamFamilyReads` is the only gate.** 2d notifies on the first `family_visible_at` and on `grade_changed` audits. 2e routes call the gate, so the rule is enforced once and tested in 2c.
- **Blocked results are never family-visible or ranked.** The teacher decides about cheating cases. 2d may add an explicit notice.
- **Never refuse student work:** submit and grade are accepted for draft, deleted or locked exams, suspended tenants and off-roster students (flagged). This is the exam twin of "never refuse money". Spec §5 keeps exam-result commands always accepted.
- **Paper entries never overwrite an online result (`result_is_online`), but an online submit always beats a paper entry.** This keeps Badawy's guard without ever rejecting a student's own work.
- **Rank is cached on the row and recomputed by one window `UPDATE` that touches only rows whose rank changed.** Devices and families get ranks without recomputing, and a regrade produces feed rows only for students whose numbers moved.
- **Ranks use competition ranking on effective percentage, among submitted or timed-out results with no pending essays.** Students can draw different totals (random sets), so percentages are comparable and raw scores are not. Pending essays would reshuffle ranks after approval.
- **Total marks = the exact sum of the student's own set, not Badawy's pool average.** The server knows each set exactly. The effective score is capped at the total, and the percentage is computed from the effective score (Badawy displayed this, but stored the raw score).
- **Marks use `bigint` hundredths and percentages round half-up at 0.01,** mirroring money. Floats would make ranks tie or split differently across devices.
- **Exam settings that change selection lock once the exam runs (`exam_locked`). Participants, graders and the show-wrong list stay editable.** Changing selection mid-exam would change sets students are already answering, while a late student can still be added.
- **Regrade (`set_key`, `cancel`, `restore`) recomputes every result in one command and writes one audit with per-student before/after.** This is spec §4.4 audit for grade changes. A cancelled question gives everyone its marks (Badawy).
- **Storage sits behind `ObjectStore`, with an in-process `MemoryObjectStore` fake that really verifies signatures and expiry.** Dev disk is nearly full and CI should not need a container for 2c logic. MinIO is opt-in (`--profile storage`), and an env-gated contract test covers the real S3 path.
- **Upload PUT URLs sign `Content-Type` and `Content-Length`.** S3 presigned PUTs cannot cap size otherwise, so the 2 MB / 5 MB limits are enforced by the store, not by trust.
- **Bank images are addressed by a client-generated `imageId` without an extension.** Questions created offline can reference an image before it uploads, and the content type lives in the object metadata.
- **The LAN secret is per tenant, versioned, stored AES-GCM under `CODE_ENC_KEY`, and a rotation keeps the previous version valid for 24 h.** It replaces Badawy's hard-coded secret. Leaking it affects one tenant only, and LAN servers that are offline mid-rotation keep working for a day. It is an app-proof, not authentication (the same caveat as Badawy).
- **Exams link to groups (composite FK). Participant, smart, bonus and grader lists are jsonb validated in the handler.** The lists are small, edited as a whole, and never queried relationally. Family reads use the `(tenant_id, student_id)` index on `exam_results`.
- **`@RequireAnyPermission` is added to the guard.** Several media routes legitimately serve more than one role, and per-service checks would break the fail-closed guard rule.
