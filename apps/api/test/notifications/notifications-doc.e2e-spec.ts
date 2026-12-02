import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { FAMILY_KINDS, STAFF_KINDS } from '../../src/notifications/kinds';

const DOC = readFileSync(join(__dirname, '../../../../docs/NOTIFICATIONS.md'), 'utf8');

/** Drift guard: docs/NOTIFICATIONS.md names every kind and every notification route (names only; shapes live in FAMILY_API.md). */
describe('docs/NOTIFICATIONS.md matches the code', () => {
  it.each([...FAMILY_KINDS, ...STAFF_KINDS])('names the kind %s', (kind) => {
    expect(DOC).toContain(`\`${kind}\``);
  });

  it.each([
    'PUT /devices/push-token',
    'DELETE /devices/push-token',
    'GET /alerts',
    'POST /alerts/seen',
    'GET /family/notifications',
    'POST /family/notifications/seen',
    'GET /family/notification-preferences',
    'PUT /family/notification-preferences',
    'PUT /family/push-token',
    'DELETE /family/push-token',
    'POST /auth/logout',
    'POST /auth/password-reset/request',
    'POST /auth/password-reset/confirm',
  ])('documents the route %s', (route) => {
    expect(DOC).toContain(`\`${route}\``);
  });

  it('links the family routes to FAMILY_API.md', () => {
    expect(DOC).toContain('FAMILY_API.md');
  });
});
