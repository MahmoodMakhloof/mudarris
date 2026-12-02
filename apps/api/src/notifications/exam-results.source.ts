import { Injectable } from '@nestjs/common';
import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { ExamFamilyReads } from '../exams/exam-family-reads.service';

/** One exam line of the daily summary (marks, never money). */
export type ExamDayResult = { examTitle: string; score: string; total: string };

/** Bound to ExamFamilyResultsSource (this file), an adapter over ExamFamilyReads.visibleOnDay; tests may override it. */
export const EXAM_RESULTS_SOURCE = Symbol('EXAM_RESULTS_SOURCE');

export interface ExamResultsSource {
  /** Family-visible results first shown on the tenant-local `date` (zone `tz`), by student id. */
  forDay(trx: Transaction<DB>, studentIds: string[], date: string, tz: string): Promise<Map<string, ExamDayResult[]>>;
}

/** The production source: reads only through ExamFamilyReads, the single family gate (2c R1, R11). */
@Injectable()
export class ExamFamilyResultsSource implements ExamResultsSource {
  constructor(private readonly reads: ExamFamilyReads) {}

  forDay(trx: Transaction<DB>, studentIds: string[], date: string, tz: string): Promise<Map<string, ExamDayResult[]>> {
    return this.reads.visibleOnDay(trx, studentIds, date, tz);
  }
}
