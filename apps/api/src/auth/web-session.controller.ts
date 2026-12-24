import { createHash } from 'node:crypto';
import { Body, Controller, HttpCode, HttpException, Inject, Post, Req, Res, UseGuards } from '@nestjs/common';
import type { Response } from 'express';
import { apiError } from '../common/api-error';
import { parseBody } from '../common/validate';
import { ENV, type Env } from '../config/env.module';
import { loginSchema, webSignupSchema } from './auth.controller';
import { AuthService } from './auth.service';
import { CsrfGuard } from './csrf.guard';
import { LoginThrottleGuard } from './login-throttle.guard';
import { Public } from './public.decorator';
import { SignupThrottleGuard } from './signup-throttle.guard';
import { REFRESH_TTL_MS } from './tokens';
import {
  clearCookieHeader,
  cookieIsSecure,
  parseCookies,
  refreshCookieHeader,
  WEB_REFRESH_COOKIE,
  webCookiePath,
} from './web-cookie';

interface WebRequest {
  ip?: string;
  headers: { cookie?: string; origin?: string };
}

const webLoginSchema = loginSchema.omit({ deviceName: true });
/** Same cap as the body-based /auth/refresh: a longer value cannot be one of ours. */
const MAX_TOKEN_LENGTH = 200;
const REFRESH_MAX_AGE_SECONDS = REFRESH_TTL_MS / 1000;

/**
 * Cookie-based staff sessions for the web app (same origin, API under /api behind Caddy). The refresh token
 * lives only in the HttpOnly `mdr_rt` cookie, scoped to `${WEB_COOKIE_PATH_PREFIX}/auth/web`; bodies carry
 * the access token only. All rotation, reuse detection and revocation is AuthService's (same as /auth/*).
 */
@Controller('auth/web')
export class WebSessionController {
  /**
   * In-flight refreshes by sha256(cookie). Two tabs that send the same cookie at the same moment share one
   * rotation instead of the loser tripping reuse detection (which would revoke the family and log the
   * teacher out). Only while the first is running: a stale cookie sent after it finished is still reuse.
   * The web client also serialises refresh across tabs (navigator.locks); this covers what slips past it.
   */
  private readonly inflight = new Map<string, Promise<{ accessToken: string; refreshToken: string }>>();

  constructor(
    private readonly auth: AuthService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  @Public()
  @Post('signup')
  @UseGuards(CsrfGuard, SignupThrottleGuard)
  async signup(@Body() body: unknown, @Req() req: WebRequest, @Res({ passthrough: true }) res: Response) {
    const b = parseBody(webSignupSchema, body);
    const s = await this.auth.signup(
      { email: b.email, password: b.password, displayName: b.displayName, teacherName: b.teacherName, honorific: b.honorific, phone: b.phone, slug: b.slug, ref: b.ref },
      { turnstileToken: b.turnstileToken, ip: req.ip ?? 'unknown' },
    );
    this.setSession(req, res, s.refreshToken);
    return { accessToken: s.accessToken, user: s.user, tenant: s.tenant };
  }

  @Public()
  @Post('login')
  @HttpCode(200)
  @UseGuards(CsrfGuard, LoginThrottleGuard)
  async login(@Body() body: unknown, @Req() req: WebRequest, @Res({ passthrough: true }) res: Response) {
    const b = parseBody(webLoginSchema, body);
    const s = await this.auth.login(b.email, b.password, 'web');
    this.setSession(req, res, s.refreshToken);
    return { accessToken: s.accessToken, user: s.user, tenant: s.tenant, mustChangePassword: s.mustChangePassword };
  }

  @Public()
  @Post('refresh')
  @HttpCode(200)
  @UseGuards(CsrfGuard)
  async refresh(@Req() req: WebRequest, @Res({ passthrough: true }) res: Response) {
    res.setHeader('Cache-Control', 'no-store');
    const token = this.cookieToken(req);
    const fail = () => {
      this.clearSession(req, res);
      return apiError(401, 'unauthorized', 'Session expired');
    };
    if (!token) throw fail();
    let next: { accessToken: string; refreshToken: string };
    try {
      next = await this.rotateOnce(token);
    } catch (e) {
      // invalid_token / token_reused: the cookie is dead either way; the web client only needs "logged out".
      if (e instanceof HttpException && e.getStatus() === 401) throw fail();
      throw e;
    }
    this.setSession(req, res, next.refreshToken);
    return { accessToken: next.accessToken };
  }

  @Public()
  @Post('logout')
  @HttpCode(204)
  @UseGuards(CsrfGuard)
  async logout(@Req() req: WebRequest, @Res({ passthrough: true }) res: Response) {
    const token = this.cookieToken(req);
    if (token) await this.auth.logout(token);
    this.clearSession(req, res);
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
    const v = parseCookies(req.headers.cookie)[WEB_REFRESH_COOKIE];
    return v && v.length <= MAX_TOKEN_LENGTH ? v : undefined;
  }

  private scope(req: WebRequest) {
    return { path: webCookiePath(this.env), secure: cookieIsSecure(this.env, req.headers.origin) };
  }

  private setSession(req: WebRequest, res: Response, refreshToken: string) {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader(
      'Set-Cookie',
      refreshCookieHeader(WEB_REFRESH_COOKIE, refreshToken, { ...this.scope(req), maxAgeSeconds: REFRESH_MAX_AGE_SECONDS }),
    );
  }

  private clearSession(req: WebRequest, res: Response) {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Set-Cookie', clearCookieHeader(WEB_REFRESH_COOKIE, this.scope(req)));
  }
}
