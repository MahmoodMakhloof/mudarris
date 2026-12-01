import { v5 } from 'uuid';

/** Fixed namespace; the Dart app (Phase 3) uses the same value to derive ids offline. */
export const EXAM_ID_NAMESPACE = 'a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54';

/** One result per (exam, student): uuid v5 of `exam_result|<examId>|<studentId>` (lowercased). */
export function examResultId(examId: string, studentId: string): string {
  return v5(`exam_result|${examId.toLowerCase()}|${studentId.toLowerCase()}`, EXAM_ID_NAMESPACE);
}

/** One exam question per (exam, bank question): uuid v5 of `exam_question|<examId>|<bankQuestionId>` (lowercased). */
export function examQuestionId(examId: string, bankQuestionId: string): string {
  return v5(`exam_question|${examId.toLowerCase()}|${bankQuestionId.toLowerCase()}`, EXAM_ID_NAMESPACE);
}
