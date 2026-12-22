/**
 * Explicit direction overrides, embeddings and isolates (U+202A-202E, U+2066-2069). Inside a name or a bio they
 * let a writer make text read as something other than what is stored: reversed, or spliced into the words
 * around it. The plain marks (LRM, RLM, ALM) and the joiners stay: Arabic and mixed text need them.
 */
const BIDI_CONTROLS = /[\u202A-\u202E\u2066-\u2069]/g;

export const stripBidiControls = (s: string): string => s.replace(BIDI_CONTROLS, '');
