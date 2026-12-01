import { Controller, Get, Inject, Param, Req } from '@nestjs/common';
import type { Kysely } from 'kysely';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { ParseUuidOr404Pipe } from '../common/uuid';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { withTenant } from '../tenancy/with-tenant';
import { FINAL_STATUSES } from './family-visibility';
import { averageOf, formatMarks, parseMarks } from './marks';

export interface ResultsSummary {
  examId: string;
  participants: number;
  absent: number;
  inProgress: number;
  submitted: number;
  timedOut: number;
  blocked: number;
  pendingEssays: number;
  /** Percentages over rankable results (status submitted/timed_out, no essay pending); null when there are none. */
  average: string | null;
  highest: string | null;
  lowest: string | null;
  ranking: {
    studentId: string;
    rank: number | null;
    effectiveScore: string;
    totalMarks: string;
    percentage: string;
    status: string | null;
    essayState: string;
    offRoster: boolean;
  }[];
}

/** One exam's results at a glance for staff (the teacher app's results screen). */
@Controller('exams/:id/results')
export class ResultsSummaryController {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  /**
   * participants = the exam's participant list or, when it is empty, the group's active non-deleted
   * students; absent = participants with no result. Status counts and the ranking cover every result
   * (off-roster included). Unknown or other-tenant exam → 404 not_found. RLS scopes the tenant; every
   * query also filters tenant_id explicitly (defence in depth, as ExamFamilyReads does).
   */
  @Get('summary')
  @RequirePermission(Permission.ViewResults)
  summary(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Exam')) id: string): Promise<ResultsSummary> {
    const examId = id.toLowerCase();
    const tenantId = req.user.tid;
    return withTenant(
      this.db,
      tenantId,
      async (trx) => {
        const exam = await trx.selectFrom('exams').select(['id', 'group_id', 'participant_student_ids']).where('tenant_id', '=', tenantId).where('id', '=', examId).executeTakeFirst();
        if (!exam) throw apiError(404, 'not_found', 'Exam not found');
        const participants =
          exam.participant_student_ids.length > 0
            ? new Set(exam.participant_student_ids.map((s) => s.toLowerCase()))
            : new Set(
                (
                  await trx
                    .selectFrom('students')
                    .select('id')
                    .where('tenant_id', '=', tenantId)
                    .where('group_id', '=', exam.group_id)
                    .where('status', '=', 'active')
                    .where('deleted_at', 'is', null)
                    .execute()
                ).map((s) => s.id),
              );
        const rows = await trx
          .selectFrom('exam_results')
          .select(['student_id', 'status', 'essay_state', 'effective_score', 'total_marks', 'percentage', 'rank', 'off_roster'])
          .where('tenant_id', '=', tenantId)
          .where('exam_id', '=', examId)
          .execute();

        const withResult = new Set(rows.map((r) => r.student_id));
        const count = (status: string) => rows.filter((r) => r.status === status).length;
        const rankable = rows.filter((r) => r.status !== null && FINAL_STATUSES.has(r.status) && r.essay_state !== 'pending').map((r) => parseMarks(r.percentage));
        const max = rankable.reduce<bigint | null>((m, p) => (m === null || p > m ? p : m), null);
        const min = rankable.reduce<bigint | null>((m, p) => (m === null || p < m ? p : m), null);
        const ranking = rows
          .map((r) => ({
            studentId: r.student_id,
            rank: r.rank,
            effectiveScore: r.effective_score,
            totalMarks: r.total_marks,
            percentage: r.percentage,
            status: r.status,
            essayState: r.essay_state,
            offRoster: r.off_roster,
          }))
          .sort((a, b) => {
            if (a.rank !== b.rank) {
              if (a.rank === null) return 1;
              if (b.rank === null) return -1;
              return a.rank - b.rank;
            }
            return a.studentId < b.studentId ? -1 : a.studentId > b.studentId ? 1 : 0;
          });
        return {
          examId,
          participants: participants.size,
          absent: [...participants].filter((s) => !withResult.has(s)).length,
          inProgress: count('in_progress'),
          submitted: count('submitted'),
          timedOut: count('timed_out'),
          blocked: count('blocked'),
          pendingEssays: rows.filter((r) => r.essay_state === 'pending').length,
          average: averageOf(rankable),
          highest: max === null ? null : formatMarks(max),
          lowest: min === null ? null : formatMarks(min),
          ranking,
        };
      },
      { isolation: 'repeatable read' },
    );
  }
}
