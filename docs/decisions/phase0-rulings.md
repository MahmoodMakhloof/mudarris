# Phase 0 (brand kit + design tokens): controller rulings and owner-review items

This phase executed docs/superpowers/plans/2026-12-02-mudarris-phase0-brand-tokens.md autonomously with SDD on 2026-12-02. The owner should review these rulings.

## For the owner to look at
- (Historical: `docs/brand/` was removed by the rebrand, see `rebrand-rulings.md`.) Key screens, light and dark: `docs/brand/screens/index.html`. Component sheet: `docs/brand/components.html`. Open both in a browser.
- Logo SVG and PNG set: `packages/brand/assets/`. Wordmark and lockups: `packages/brand/assets/svg/wordmark-*.svg` and `lockup-*.svg`.
- The shadda on the Play icon takes about 50% of the width. One constant changes it if you want it bigger.
- The Arabic accent names are my wording: شمبانيا، سفير، زمرد، جمشت، نحاس، جرافيت، بترولي، ياقوت أحمر.
- The logo SVGs were authored from the approved mockup. A designer may refine the curves later.

## Rulings
Each ruling ends with what it would cost if it turns out wrong.
- **P0-ALL:** All preflight rulings C1–C10 are accepted. Cost: rework per item.
- **P0-OWNER:** Owner approval is not a blocking gate. Work continues, and the items above are listed for review. Cost: one redesign iteration.
- **P0-LS:** Arabic letterSpacing is 0 everywhere. This is enforced in the schema, the emitters, the theme and the tests, because non-zero spacing breaks cursive joining. Cost: none.
- **P0-MONO:** Icons under 48 px (tray, notification) use the favicon or the shadda-only artwork, not the hairline mono icon. Cost: one asset swap.
- **P0-SHADDA:** The wordmark shadda is 0.48× the font size, the mockup's own ratio, instead of 0.48× the cap height. Cost: one constant.
- **P0-PRINT:** The tagline in the print wordmark uses gold spot #A67C34. Cost: one colour.
- **P0-DIGITS:** Numbers use Western digits in the apps, the web and notifications, and a lint enforces it. Cost: one formatting switch.
- **P0-ACCENT:** The teacher accent is used as a fill only, with on-accent text on top. It is never used as text or a border directly on the dark background. A dark-mode accent set is deferred to a designer. Cost: one token set.

## Deferred
- A generator for a single kit.css source. Today a verbatim test guards it.
- Inline styles on screens should become modifier classes.
- A raster comparison for the wordmark shadda.
- Parsing `ogSvg` instead of slicing lines.
- A directory check for the ICO.
- `outline` → a mid-tone token.
- A danger-border polish pass.
- The RTL lint misses `fromLTRB`, `BorderRadius.only` and `Border(left/right)`.
- `MdCard(inverse)` theme caching.
- Registering font licences with `LicenseRegistry`.
- The pnpm-layout glob in the README's `outputFileTracingIncludes` example (check it in Phase 5).
- The mono-icon tiles on components.html render empty. Check this.
- For Phase 5:
  - `next/font` variables must win over `--md-font-*`.
  - Tailwind radius overrides.
  - `@mudarris/brand/shape` is server-only (harfbuzzjs uses top-level await).
  - Import tokens.css after `@import "tailwindcss"`.
- For Phases 3 and 4:
  - Launcher background is #0A0A0B.
  - The notification icon is `ic_stat_mudarris`.
  - The iOS icon is `ios-1024.png` (opaque).
