import { z } from 'zod';
import { stripBidiControls } from '../common/text';

/** The name a guardian signs with: one line, no direction tricks, 2 to 80 characters as Postgres counts them. */
export const guardianName = z
  .string()
  .transform((s) => stripBidiControls(s).replace(/\s+/g, ' ').trim())
  .refine((s) => [...s].length >= 2 && [...s].length <= 80, 'must be 2-80 characters');
