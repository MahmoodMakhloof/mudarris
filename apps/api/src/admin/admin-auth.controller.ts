import { createHash } from 'node:crypto';
import { Body, Controller, HttpCode, HttpException, Inject, Post, Req, Res, UseGuards } from '@nestjs/common';
import type { Response } from 'express';
import { z } from 'zod';
import { CsrfGuard } from '../auth/csrf.guard';
import { Public } from '../auth/public.decorator';
import { clearCookieHeader, cookieIsSecure, parseCookies, refreshCookieHeader } from '../auth/web-cookie';
import { apiError } from '../common/api-error';
import { parseBody } from '../common/validate';
import { ENV, type Env } from '../config/env.module';
import { AdminAuthService } from './admin-auth.service';
import { AdminLoginThrottleGuard } from './admin-login-throttle.guard';

/** The admin refresh-token cookie (HttpOnly), distinct from the staff `mdr_rt`. */
export const ADMIN_REFRESH_COOKIE = 'mdr_admin_rt';
/** Browser-side path of /admin/auth (the API sits under WEB_COOKIE_PATH_PREFIX behind Caddy). */
export const adminCookiePath = (env: Pick<Env, 'WEB_COOKIE_PATH_PREFIX'>) => `${env.WEB_COOKIE_PATH_PREFIX}/admin/auth`;

// Shape only; anything wrong in the values is the single 401 invalid_credentials (no hint which part failed).
const adminLoginSchema = z.object({
  email: z.string().trim().min(1).max(320),
  password: z.string().min(1).max(1024),
  totp: z.string().max(16),
});
/** Our refresh tokens are 43 base64url chars; a longer value cannot be one. */
const MAX_TOKEN_LENGTH = 200;

interface WebRequest {
  headers: { cookie?: string; origin?: string };
}

/**
 * Platform admin sessions for the web admin pages. Every route is CSRF-checked (Task 5 guard); the refresh
 * token lives only in the HttpOnly `mdr_admin_rt` cookie scoped to `${WEB_COOKIE_PATH_PREFIX}/admin/auth`.
 */
@Controller('admin/auth')
export class AdminAuthController {
  /**
   * In-flight refreshes by sha256(cookie): two admin tabs sending the same cookie at the same moment share one
   * rotation, instead of the second presenting a just-rotated-out hash and tripping reuse detection (which
   * revokes the session). Only while the first is running; a stale cookie sent after it finished is reuse.
   */
  private readonly inflight = new Map<string, Promise<{ accessToken: string; refreshToken: string; maxAgeSeconds: number }>>();

  constructor(
    private readonly auth: AdminAuthService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  @Public()
  @Post('login')
  @HttpCode(200)
  @UseGuards(CsrfGuard, AdminLoginThrottleGuard)
  async login(@Body() body: unknown, @Req() req: WebRequest, @Res({ passthrough: true }) res: Response) {
    const b = parseBody(adminLoginSchema, body);
    const s = await this.auth.login(b.email, b.password, b.totp);
    this.setCookie(req, res, s.refreshToken, s.maxAgeSeconds);
    return { accessToken: s.accessToken, admin: s.admin };
  }

  @Public()
  @Post('refresh')
  @HttpCode(200)
  @UseGuards(CsrfGuard)
  async refresh(@Req() req: WebRequest, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store');
    const token = this.cookieToken(req);
    const fail = () => {
      this.clearCookie(req, res);
      return apiError(401, 'unauthorized', 'Session expired');
    };
    if (!token) throw fail();
    let s: { accessToken: string; refreshToken: string; maxAgeSeconds: number };
    try {
      s = await this.rotateOnce(token);
    } catch (e) {
      // Unknown, reused (session now revoked), revoked or past absolute expiry: the client only needs "logged out".
      if (e instanceof HttpException && e.getStatus() === 401) throw fail();
      throw e;
    }
    this.setCookie(req, res, s.refreshToken, s.maxAgeSeconds);
    return { accessToken: s.accessToken };
  }

  @Public()
  @Post('logout')
  @HttpCode(204)
  @UseGuards(CsrfGuard)
  async logout(@Req() req: WebRequest, @Res({ passthrough: true }) res: Response) {
    const token = this.cookieToken(req);
    if (token) await this.auth.logout(token);
    this.clearCookie(req, res);
  }

  private rotateOnce(token: string) {
    const key = createHash('sha256').update(token).digest('hex');
    let p = this.inflight.get(key);
    if (!p) {
      p = this.auth.refresh(token).finally(() => this.inflight.delete(key));
      this.inflight.set(key, p);
    }
    return p;
  }

  private cookieToken(req: WebRequest): string | undefined {
    const v = parseCookies(req.headers.cookie)[ADMIN_REFRESH_COOKIE];
    return v && v.length <= MAX_TOKEN_LENGTH ? v : undefined;
  }

  private scope(req: WebRequest) {
    return { path: adminCookiePath(this.env), secure: cookieIsSecure(this.env, req.headers.origin) };
  }

  private setCookie(req: WebRequest, res: Response, token: string, maxAgeSeconds: number) {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Set-Cookie', refreshCookieHeader(ADMIN_REFRESH_COOKIE, token, { ...this.scope(req), maxAgeSeconds }));
  }

  private clearCookie(req: WebRequest, res: Response) {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Set-Cookie', clearCookieHeader(ADMIN_REFRESH_COOKIE, this.scope(req)));
  }
}
