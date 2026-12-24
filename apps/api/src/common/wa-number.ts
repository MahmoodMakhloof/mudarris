import { canonicalEgyptPhone } from './egypt';

/**
 * What wa.me takes: the country code, then the number, digits only. An Egyptian mobile may be written as people write it
 * (01012345678); any other number needs its country code (+966…). Null when it is neither.
 */
export function waNumber(input: string): string | null {
  const local = canonicalEgyptPhone(input);
  if (local) return `2${local}`;
  return /^(?:\+|00)([1-9][0-9]{7,14})$/.exec(input.replace(/[\s\-.()]/g, ''))?.[1] ?? null;
}
