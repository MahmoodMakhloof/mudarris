/**
 * Deterministic JSON: object keys sorted (recursively, by UTF-16 code unit order),
 * array order kept, `undefined` members dropped exactly as JSON.stringify drops them.
 * Two JSON-equal values always produce the same string, whatever their key order.
 */
export function canonicalJson(value: unknown): string {
  return JSON.stringify(sortKeys(value)) ?? 'null';
}

function sortKeys(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value !== null && typeof value === 'object' && !(value instanceof Date)) {
    // Null-prototype target: a plain `out['__proto__'] = x` would set the prototype and drop the key.
    const out: Record<string, unknown> = Object.create(null);
    for (const k of Object.keys(value).sort()) {
      Object.defineProperty(out, k, { value: sortKeys((value as Record<string, unknown>)[k]), enumerable: true, writable: true, configurable: true });
    }
    return out;
  }
  return value;
}
