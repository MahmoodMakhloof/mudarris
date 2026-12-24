import { Body, Controller, Get, HttpCode, Post, Put, Req, UseGuards } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { z } from 'zod';
import { Public } from '../auth/public.decorator';
import { stripBidiControls } from '../common/text';
import { parseBody } from '../common/validate';
import { AdminAnyGuard } from './admin-any.guard';
import type { AdminRequest } from './admin-jwt.guard';
import { AdminConsentService } from './admin-consent.service';

const reason = z.string().trim().min(1).max(500);
/** Paragraphs stay: at most one empty line between two. */
const text = z
  .string()
  .transform((v) => stripBidiControls(v).replace(/\r\n?/g, '\n').replace(/[ \t]+$/gm, '').replace(/\n{3,}/g, '\n\n').trim())
  .refine((v) => [...v].length >= 80 && [...v].length <= 8000, 'must be 80-8000 characters');

const textBody = z.object({ text, askAgain: z.boolean(), reason }).strict();
const switchBody = z.object({ asked: z.boolean(), reason }).strict();

const actor = (req: AdminRequest): string | null => req.admin?.id ?? null;

/** The guardian's consent: its text and its switch. Same callers and guards as AdminPlansController. */
@Public()
@UseGuards(AdminAnyGuard)
@Throttle({ default: { limit: 60, ttl: 60_000 } })
@Controller('admin/consent')
export class AdminConsentController {
  constructor(private readonly consent: AdminConsentService) {}

  @Get()
  show() {
    return this.consent.show();
  }

  @Post('texts')
  addText(@Req() req: AdminRequest, @Body() body: unknown) {
    const b = parseBody(textBody, body);
    return this.consent.addText(b.text, b.askAgain, b.reason, actor(req));
  }

  @Put()
  @HttpCode(200)
  setAsked(@Req() req: AdminRequest, @Body() body: unknown) {
    const b = parseBody(switchBody, body);
    return this.consent.setAsked(b.asked, b.reason, actor(req));
  }
}
