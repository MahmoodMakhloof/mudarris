import { Injectable } from '@nestjs/common';
import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import type { FamilyContext } from '../family/family-auth.guard';
import type { FamilyExamDetail, FamilyExamResultSummary, FamilyExamsSource } from '../family/exams.source';
import { familyExamDetail, familyExamSummary } from '../family/views/exam.view';
import { ExamFamilyReads } from './exam-family-reads.service';

/**
 * R1: the Phase 2c FAMILY_EXAMS_SOURCE. Reads only through ExamFamilyReads (the single visibility
 * gate) and maps rows to the family shape (never ResultView). Query budget: latest = 1 query, list =
 * 1 (+1 when the page is full, for ties), detail = 2 (+1 for an essay marked on paper); nothing per exam.
 */
@Injectable()
export class FamilyExamsAdapter implements FamilyExamsSource {
  constructor(private readonly reads: ExamFamilyReads) {}

  async list(trx: Transaction<DB>, f: FamilyContext, opts: { limit: number; before?: string }): Promise<FamilyExamResultSummary[]> {
    return (await this.reads.summaries(trx, f.tenantId, f.studentId, opts)).map(familyExamSummary);
  }

  async latest(trx: Transaction<DB>, f: FamilyContext): Promise<FamilyExamResultSummary | null> {
    const [row] = await this.reads.summaries(trx, f.tenantId, f.studentId, { limit: 1, splitTies: true });
    return row ? familyExamSummary(row) : null;
  }

  async detail(trx: Transaction<DB>, f: FamilyContext, examId: string): Promise<FamilyExamDetail | null> {
    const d = await this.reads.detail(trx, f.tenantId, f.studentId, examId);
    return d ? familyExamDetail(d.row, d.answers, d.photoUrls) : null;
  }
}
