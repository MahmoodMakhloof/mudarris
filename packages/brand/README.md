# @mudarris/brand

The logo of «مدرِس», its colours and the generated logo files.
`pnpm build` writes `assets/`; `pnpm check` fails if the files drift from the source.

## The logo

- **Mark**: مـ, the opening letter of the name: a ring on its line. White on a green tile (`svg/icon.svg`).
- **Word**: «مدرِس», drawn with one pen width. Ink letters and a green kasra under the ر on light grounds, white letters on dark or green ones.
- **Lockup**: the tile on the right of the word (`svg/lockup-horizontal-{light,dark}.svg`).
- Keep clear space of half the tile around it. Do not recolour, outline, tilt or add a shadow.

## Entry points

| Import | Runtime | Contents |
| --- | --- | --- |
| `@mudarris/brand` | anywhere (client, edge, server) | geometry (`MARK_D`, `WORD_D`, `MARK_STROKES`), colours (`BRAND`, `WORDMARK_COLORS`, `LAUNCHER_BACKGROUND`), SVG string helpers. No `node:fs`, no WASM. |
| `@mudarris/brand/shape` | Node server only | `shapeToPaths`, `fontMetrics`, `translatePath`, `buildSvgs`. Loads HarfBuzz (WASM, top-level await). |
| `@mudarris/brand/assets/*` | files | generated SVG, PNG and ICO. |

The package ships TypeScript source: Next.js consumers must add it to `transpilePackages`.
`shapeToPaths(font, text, size)` takes a path, a `file:` URL or the font bytes. The fonts live in `packages/mudarris_design/fonts`.

## App icons

- **Launcher background colour: `#0B7A5C`** (`LAUNCHER_BACKGROUND`), also the splash background.
- Android adaptive: `png/adaptive-{foreground,background,monochrome}-432.png`.
- iOS: `png/ios-1024.png`, full bleed, RGB with no alpha channel (App Store Connect rejects alpha).
- Android notification icon: `png/ic_stat_mudarris-<density>.png`, the mark in white on transparent at 24 dp. Copy each to
  `android/app/src/main/res/drawable-<density>/ic_stat_mudarris.png`.
