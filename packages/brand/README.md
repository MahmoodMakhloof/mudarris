# @mudarris/brand

Logo geometry, brand colours and the generated logo assets for Mudarris («مدرّس»).
`pnpm build` regenerates `assets/`; `pnpm check` (and `--strict`) fails if they drift.

## Entry points

| Import | Runtime | Contents |
| --- | --- | --- |
| `@mudarris/brand` | anywhere (client, edge, server) | geometry (`SHADDA_D`, `SQUIRCLE`…), colours (`ICON_COLORS`, `WORDMARK_COLORS`, `LAUNCHER_BACKGROUND`), `WORDMARK` layout constants, SVG string helpers (`svgDoc`, `roundedRectPath`, gradients). No `node:fs`, no WASM, no polygon-clipping. |
| `@mudarris/brand/shape` | Node server only | `shapeToPaths`, `fontMetrics`, `translatePath`, `buildWordmarks`, `buildIcons`, `outlineStroke`, `FONTS`. Loads HarfBuzz (WASM, top-level await) and reads fonts with `node:fs`. |
| `@mudarris/brand/assets/*`, `@mudarris/brand/fonts/*` | files | generated SVG/PNG/ICO and the bundled TTFs. |

The package ships TypeScript source: Next.js consumers must add it to `transpilePackages`.

`shapeToPaths(font, text, size)` takes a path, a `file:` URL or the font bytes (`Uint8Array`).
`FONTS.elMessiriBold()` / `FONTS.plexArabicLight()` return static `new URL('../fonts/<File>.ttf', import.meta.url)`
references, resolved on first call. On Vercel the font files must be traced into the
serverless function explicitly:

```js
// next.config.mjs (Phase 5, apps/web)
export default {
  transpilePackages: ['@mudarris/brand', '@mudarris/tokens'],
  outputFileTracingIncludes: {
    // every route that imports @mudarris/brand/shape (OG images)
    '/**': ['../../packages/brand/fonts/*.ttf', '../../node_modules/.pnpm/harfbuzzjs@*/node_modules/harfbuzzjs/dist/*.wasm'],
  },
};
```

## App icons (Phases 3 and 4)

- **Launcher background colour: `#0A0A0B`** (onyx, `LAUNCHER_BACKGROUND`). Use it for the
  Android adaptive-icon background colour, the splash/launch screen background and
  `flutter_launcher_icons` `adaptive_icon_background` / `background_color_ios`.
- Android adaptive: `png/adaptive-{foreground,background,monochrome}-432.png`.
- iOS: `png/ios-1024.png`, full-bleed onyx with the gold shadda, RGB with no alpha
  channel (App Store Connect rejects alpha). `png/icon-1024.png` keeps transparent
  squircle corners and is not for iOS.
- Android notification small icon: `png/ic_stat_mudarris-<density>.png`, the shadda in white on
  transparent at 24 dp (mdpi 24, hdpi 36, xhdpi 48, xxhdpi 72, xxxhdpi 96 px). Copy each to
  `android/app/src/main/res/drawable-<density>/ic_stat_mudarris.png` and reference
  `@drawable/ic_stat_mudarris` from FCM (`com.google.firebase.messaging.default_notification_icon`).
- Small monochrome uses (tray, notification, under 48 px) use the favicon or the shadda-only
  variants, not `icon-mono-*` (ruling P0-MONO).
