import { ArgumentsHost, Catch, ExceptionFilter, HttpException, Logger } from '@nestjs/common';
import type { Response } from 'express';

const STATUS_CODES: Record<number, string> = {
  400: 'bad_request',
  401: 'unauthorized',
  403: 'forbidden',
  404: 'not_found',
  405: 'method_not_allowed',
  409: 'conflict',
  413: 'payload_too_large',
  429: 'rate_limited',
};

/** Every error leaves the API as { error: { code, message, details? } }; internals never leak. */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly logger = new Logger(AllExceptionsFilter.name);

  catch(exception: unknown, host: ArgumentsHost) {
    const res = host.switchToHttp().getResponse<Response>();
    if (exception instanceof HttpException) {
      const status = exception.getStatus();
      const body = exception.getResponse();
      let code = STATUS_CODES[status] ?? 'error';
      let message = exception.message;
      let details: object | undefined;
      if (typeof body === 'object' && body !== null) {
        const b = body as { code?: unknown; message?: unknown; details?: unknown };
        if (typeof b.code === 'string') code = b.code;
        if (typeof b.message === 'string') message = b.message;
        if (typeof b.details === 'object' && b.details !== null && !Array.isArray(b.details)) details = b.details;
      }
      res.status(status).json({ error: { code, message, ...(details ? { details } : {}) } });
      return;
    }
    // body-parser (http-errors) failures: client errors with a safe status, e.g. 413 / malformed JSON.
    const e = exception as { expose?: unknown; status?: unknown };
    if (e && e.expose === true && typeof e.status === 'number' && e.status >= 400 && e.status < 500) {
      const status = e.status;
      const message = status === 413 ? 'Request body is too large' : 'Malformed request';
      res.status(status).json({ error: { code: STATUS_CODES[status] ?? 'bad_request', message } });
      return;
    }
    this.logger.error(exception instanceof Error ? (exception.stack ?? exception.message) : String(exception));
    res.status(500).json({ error: { code: 'internal_error', message: 'Internal server error' } });
  }
}
