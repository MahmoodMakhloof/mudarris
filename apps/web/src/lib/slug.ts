/** The API's slug rule (apps/api settings; the column is citext). Client- and edge-safe. */
export const SLUG_RE = /^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$/;
