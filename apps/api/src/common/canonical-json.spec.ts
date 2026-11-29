import { canonicalJson } from './canonical-json';

describe('canonicalJson', () => {
  it('sorts object keys recursively and keeps array order', () => {
    expect(canonicalJson({ b: 1, a: { d: [3, { z: 1, y: 2 }], c: null } })).toBe('{"a":{"c":null,"d":[3,{"y":2,"z":1}]},"b":1}');
    expect(canonicalJson({ x: 1, y: 2 })).toBe(canonicalJson({ y: 2, x: 1 }));
  });

  it('drops undefined members like JSON.stringify and encodes scalars', () => {
    expect(canonicalJson({ a: undefined, b: 'ب' })).toBe('{"b":"ب"}');
    expect(canonicalJson([undefined])).toBe('[null]');
    expect(canonicalJson('s')).toBe('"s"');
    expect(canonicalJson(undefined)).toBe('null');
  });

  it('distinguishes different values', () => {
    expect(canonicalJson({ a: '1' })).not.toBe(canonicalJson({ a: 1 }));
    expect(canonicalJson([1, 2])).not.toBe(canonicalJson([2, 1]));
  });

  it('keeps a __proto__ own key (JSON.parse creates one) instead of dropping it', () => {
    const withProto = JSON.parse('{"a":1,"__proto__":{"x":1}}');
    expect(canonicalJson(withProto)).not.toBe(canonicalJson({ a: 1 }));
    expect(canonicalJson(withProto)).toBe('{"__proto__":{"x":1},"a":1}');
  });
});
