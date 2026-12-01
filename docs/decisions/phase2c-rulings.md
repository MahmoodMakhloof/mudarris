# Phase 2c (exams): controller rulings and deferred items

The controller ran docs/superpowers/plans/2026-12-01-mudarris-phase2c-exams.md autonomously with SDD from 2026-12-01 to 2026-12-02. The owner should review these rulings. Each one ends with what it costs if it turns out to be wrong.

## Rulings
- **R1.** 2c provides the FamilyExamsSource adapter over ExamFamilyReads, which is the only visibility gate, and binds it to FAMILY_EXAMS_SOURCE. Signed URLs in family bodies are signed at the start of the UTC hour with a TTL of 3600+300 s, so family ETags stay stable. Cost if wrong: a revoked URL stays valid for up to 1 h + 300 s.
- **R2.** Family exam mark keys are score, totalMarks, percent, marks and maxMarks, under exams/latestExam. Cost if wrong: low.
- **R3.** Exam id and question-set hashing lowercase uuid inputs. optionOrder applies only to MCQs that the student sees without optionsInImage. hardCount 0 is the same as null, which means floor(n/5). Cost if wrong: low.
- **R4.** Cancelled essay questions never count toward essaysTotal or pending. Cost if wrong: low.
- **R5.** A result is family-visible only when totalMarks > 0 and the approval gate has passed. R11 replaces R5's "not draft" condition.
- **R6.** The exam_result.grade_changed audit fires when a family-visible result's grade changes. It carries the after-state familyVisible and no rank. Cost if wrong: one condition change.
- **R7.** In paper entry, an overrideScore above the student's total is rejected with marks_exceed_exam. Cost if wrong: teachers cannot type over-total scores (bonus covers that case).
- **R8.** marksPool includes cancelled questions, because a cancelled question gives everyone full marks. Cost if wrong: a summary label changes.
- **R9.** There is no negative manual_bonus in v1. Cost if wrong: one signed parse path.
- **R10.** The LAN-secret rotate response omits secret values unless the caller is the owner or holds run_exams. Cost if wrong: one extra GET.
- **Task 11 paging.** A family exam page never ends in the middle of a tie, so items may exceed limit. Cost if wrong: a page grows by the size of the tie.
- **R11.** Results become family-visible only once the exam is **finished**. Moving the exam from finished back to running hides them again. This stops an early finisher from sending the answer key to classmates who are still sitting the exam. Cost if wrong: families wait until the teacher ends the exam.
- **R12.** Each submission records the exam status at the moment it was received (migration 0026). Once the exam leaves draft, submissions received while it was draft are ignored. This keeps a teacher's try-outs on real students out of real results. Cost if wrong: a deliberate submission made during draft is discarded.
- **R13.** Until the exam is finished, the exam_results feed nulls per-answer correctness for non-essay answers. Totals stay visible. This stops a grader from inferring the key mid-run. Cost if wrong: the teacher sees per-question correctness only after finishing. The totals side channel remains.
- **R14 (parked).** Essay grades and manual bonus given during a draft try-out still carry into the real run. Approval gating keeps the result pending until the teacher approves. **Fix before the first production exam:** ignore essay grade events older than the receipt of the winning submission.
- **R15 (parked).** Paper entry made while the exam is in draft is accepted, then ignored after draft. Before the Phase 3 paper screen, either document this or reject it in record_paper. Cost if wrong: the teacher re-types the sheets.

## Before launch
- Run the S3 contract test once against MinIO. Add S3 client timeouts and retries.
- Canonical submit hash (T6-m1) is done. Do not change the hash after the first production exam.
- Refuse a PUT URL for an answer photoId that already exists or is already referenced (T7-m3).
- Storage GC for superseded exam files and orphaned photos (T5-m5).
- R14 (see above).

## Deferred minors
- Make the memory fake require Content-Type on PUT, change the SEGMENT regex to a real UUID check, and invert the NODE_ENV guard (memory store only in test and development).
- Add the extra question-set vectors and the Dart port notes before Phase 3.
- Audit rows embed answer keys. Gate any future audit read route to the owner or create_exams.
- exam.patch revalidates stale participant ids. Clients prune deleted students.
- A grade outside the student's question set is stored and ignored (T7-m6). Validate all contentTypes before signing (T7-m7).
- LAN-secret rotate: take a per-tenant lock instead of the retry loop (T10-m2). Bind ciphertext AAD to tenant|version (T10-m3).
- A deleted exam's summary stays readable (document this). pendingEssays should count final statuses only.
- The R13 redaction also hides a teacher's own paper numeric markings in the feed. The Phase 3 paper screen keeps a local copy.
- touchResults needs a cursor-based test. A reset row shows bonus 0 next to a non-zero manual_bonus.
- recompute runs per row, which is fine up to about 500 results. Revisit if exams grow larger.
- Phase 2d: the notifier must notify only when grade_changed after.familyVisible is true.
- Release note: deploy now requires the S3_BUCKET, S3_ACCESS_KEY_ID and S3_SECRET_ACCESS_KEY env vars (see RUNBOOK).
