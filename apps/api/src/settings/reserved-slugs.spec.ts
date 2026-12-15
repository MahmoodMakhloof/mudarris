import RESERVED from './reserved-slugs.json';
import { RESERVED_SLUGS } from './profile.service';

describe('reserved-slugs.json', () => {
  it('is a sorted, unique, lowercase list of strings', () => {
    expect(Array.isArray(RESERVED)).toBe(true);
    for (const s of RESERVED) {
      expect(typeof s).toBe('string');
      expect(s).toBe(s.toLowerCase());
      expect(s.trim()).toBe(s);
      expect(s.length).toBeGreaterThan(0);
    }
    expect([...RESERVED].sort()).toEqual(RESERVED);
    expect(new Set(RESERVED).size).toBe(RESERVED.length);
  });

  it('keeps the original words and the web route segments', () => {
    for (const s of ['admin', 'api', 'app', 'www', 'login', 'signup', 'pricing', 'register', 'help', 'support', 'static', 'assets', '_next', 'mudarris',
      'dashboard', 'forgot-password', 'reset-password', 'healthz', 'og', 'web-api', 'privacy', 'terms', 'sitemap', 'robots']) {
      expect(RESERVED).toContain(s);
    }
  });

  it('is the list the API enforces', () => {
    expect(RESERVED_SLUGS).toEqual(RESERVED);
  });
});
