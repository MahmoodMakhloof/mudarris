/** A referral code from the address bar (`T-…`, `fam_…`), or undefined when it cannot be one (the API allows 40 characters). */
export function cleanRef(raw: string | string[] | undefined): string | undefined {
  const v = (Array.isArray(raw) ? raw[0] : raw)?.trim();
  return v && /^[A-Za-z0-9_-]{1,40}$/.test(v) ? v : undefined;
}
