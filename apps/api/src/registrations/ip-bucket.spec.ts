import { ipBucket } from './ip-bucket';

describe('ipBucket', () => {
  it('keeps IPv4 and unwraps IPv4-mapped IPv6', () => {
    expect(ipBucket('203.0.113.7')).toBe('203.0.113.7');
    expect(ipBucket('::ffff:203.0.113.7')).toBe('203.0.113.7');
  });
  it('buckets IPv6 by /64', () => {
    const a = ipBucket('2001:db8:1:2:aaaa:bbbb:cccc:dddd');
    expect(a).toBe('2001:db8:1:2::/64');
    expect(ipBucket('2001:0DB8:0001:0002::1')).toBe(a);
    expect(ipBucket('2001:db8:1:3::1')).not.toBe(a);
    expect(ipBucket('::1')).toBe('0:0:0:0::/64');
  });
  it('passes through unknown', () => {
    expect(ipBucket('unknown')).toBe('unknown');
  });
});
