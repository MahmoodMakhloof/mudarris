import { HttpException } from '@nestjs/common';
import { AllExceptionsFilter } from './all-exceptions.filter';

function run(ex: unknown) {
  let out: { status?: number; body?: unknown } = {};
  const res = { status: (s: number) => ({ json: (b: unknown) => (out = { status: s, body: b }) }) };
  new AllExceptionsFilter().catch(ex, { switchToHttp: () => ({ getResponse: () => res }) } as never);
  return out;
}

describe('AllExceptionsFilter details', () => {
  it('forwards an object details field', () => {
    const r = run(new HttpException({ code: 'plan_limit_reached', message: 'm', details: { resource: 'student', limit: 120, used: 120, upgrade_hint: 'upgrade_plan' } }, 403));
    expect(r).toEqual({ status: 403, body: { error: { code: 'plan_limit_reached', message: 'm', details: { resource: 'student', limit: 120, used: 120, upgrade_hint: 'upgrade_plan' } } } });
  });
  it('leaves other errors byte-identical (no details key)', () => {
    expect(run(new HttpException({ code: 'email_taken', message: 'x' }, 409)).body).toEqual({ error: { code: 'email_taken', message: 'x' } });
    expect(JSON.stringify(run(new HttpException('nope', 404)).body)).toBe('{"error":{"code":"not_found","message":"nope"}}');
    expect(JSON.stringify(run(new HttpException({ code: 'c', message: 'm', details: 'str' }, 400)).body)).toBe('{"error":{"code":"c","message":"m"}}');
  });
});
