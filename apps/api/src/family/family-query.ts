import { z } from 'zod';
import { addMonths, zMonth } from '../common/dates';
import { apiError } from '../common/api-error';

/** Earliest month a family read may name (same floor as money). */
const MIN_FAMILY_MONTH = '2020-01';

/** `?month=YYYY-MM` only; any other query key is a 400 (never silently honoured). */
export const zFamilyMonthQuery = z.object({ month: zMonth.optional() }).strict();

/** 2020-01 .. tenant current month + 2, else 400 validation_failed. */
export function assertFamilyMonth(month: string, currentMonth: string): void {
  const max = addMonths(currentMonth, 2);
  if (month < MIN_FAMILY_MONTH || month > max) throw apiError(400, 'validation_failed', `month must be between ${MIN_FAMILY_MONTH} and ${max}`);
}
