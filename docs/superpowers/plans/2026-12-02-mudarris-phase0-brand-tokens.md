# Mudarris Phase 0: Brand Kit and Design Tokens Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** This phase produces one source of truth for the «مدرّس» look: an outlined, font-free SVG logo set with raster exports, and a tokens package generated into CSS/Tailwind and into a Flutter design package. On top of that come a Flutter component library with golden tests in light and dark, an HTML component sheet, and key screen designs for owner approval.

**Architecture:** There are three workspace packages. Everything generated is committed, and a `check` script regenerates it and fails on any diff, so the Flutter apps (no Node at build time) and the web app (Phase 5) consume plain files.
- `packages/tokens` (Node). `tokens.json` → `scripts/build.ts` → `dist/tokens.css` (CSS variables plus a Tailwind v4 `@theme` block), `dist/tokens.ts`, and `../mudarris_design/lib/src/tokens.g.dart`.
- `packages/mudarris_design` (Flutter package `mudarris_design`). Generated constants, a hand-written `ThemeData` for light and dark, bundled fonts, and core widgets. Phases 3 and 4 depend on it by path.
- `packages/brand` (Node). Logo geometry is hand-written as stroke paths plus El Messiri glyph outlines (shaped with HarfBuzz). Our own outliner converts strokes into filled paths. resvg rasterises the PNG and ICO exports. Output goes to `packages/brand/assets/`. The component sheet and key screens are HTML under `docs/brand/`.

**Tech Stack:** Node 22, pnpm 10.28, TypeScript 5, `tsx` (script runner), vitest 4. Dev dependencies, the only new ones:
- `harfbuzzjs` (WASM shaper, about 1 MB);
- `svg-path-properties` (path sampling);
- `polygon-clipping` (polygon union);
- `@resvg/resvg-js` (SVG → PNG);
- `ajv` (tokens schema).

Flutter 3.38 (already installed at `/opt/homebrew/bin/flutter`), with the `flutter_test` goldens. No Figma, no Inkscape, no browser download.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md` §8b (brand and UI/UX), §3.4 (per-teacher branding on top of the frame). Roadmap row 0: `docs/superpowers/plans/2026-11-29-mudarris-roadmap.md`. Approved references: `docs/brand/logo-c-colors.html` (option 1, onyx) and `docs/brand/ui-direction.html`.

## Global Constraints

- **Palette (spec §8b, verbatim):**
  - onyx `#0A0A0B` / `#161618`
  - ivory `#FAF7F0`
  - paper `#FFFFFF`
  - hairline `#ECE6DA`
  - muted `#77716A`
  - champagne gradient `#F6E7C1 → #D9B46A → #A67C34`, with stops at 0 / 0.45 / 1 as in `logo-c-colors.html`, 135° (x1=0, y1=0, x2=1, y2=1)
  - solid gold fallback `#C9A45C`
  - status green `#2F7D5B`
  - status brick `#B5542F`

  These hex values never change. Derived colours (soft fills, dark-mode text) may be tuned only to pass contrast tests, and the tuned value is recorded in `tokens.json` `$comment`.
- **Gold is reserved for what matters:** key numbers, the primary action and the active state. No token named `gold*` is used for body text or for borders of ordinary cards.
- **Fonts:** El Messiri (display: headings and big numbers) at weights 600 and 700. IBM Plex Sans Arabic (UI and body) at 300, 400, 500, 600 and 700.
  - Both are SIL OFL and bundled as files. No runtime font fetching anywhere: not Google Fonts CSS, not the `google_fonts` Flutter package.
  - TTFs come from the `google/fonts` GitHub repo (`ofl/elmessiri`, `ofl/ibmplexsansarabic`). Each folder's `OFL.txt` is committed next to the files.
- **Light and dark on every surface.** The theme follows the device setting (`ThemeMode.system` / `prefers-color-scheme`). Each colour token has both a `light` and a `dark` value, and the build fails if one is missing.
- **RTL first.** Flutter widgets use `EdgeInsetsDirectional` and `AlignmentDirectional` only. CSS uses logical properties only (`margin-inline-start`, `padding-inline`, `inset-inline-end`). A lint test greps for `EdgeInsets.only(left|right`, `Alignment.centerLeft|Right`, `margin-left|right`, `padding-left|right` and `text-align: left|right` and fails on any hit.
- **Contrast (WCAG 2.1):**
  - text and textMuted on bg and on surface ≥ 4.5:1 in both modes;
  - `onGold` on `gold` ≥ 4.5:1;
  - every status text on its soft fill ≥ 4.5:1;
  - every teacher accent on its `on` colour ≥ 4.5:1.
- **Logo files are vector paths only.** No `<text>`, `<style>`, `@import`, `<image>`, `<filter>`, `font-family` or external references, and no `stroke` attribute in any file under `packages/brand/assets/svg/`. A test enforces this.
- **Deterministic output.** Numbers are rounded to 2 decimals, key order is stable, and no timestamps appear. `pnpm -r check` fails on any diff between committed and regenerated output.
- **Superseded assets.** The untracked files in `~/Projects/DM-saas-merge/apps/landing/public/brand/` (`mudarris-icon.svg`, `mudarris-logo-*.svg`, `preview.html`) are the **old blue/teal "M" logo** that spec §8b retires. They also depend on a Google Fonts `@import`. Do not copy or reference them. The owner can delete them.
- **Designer handoff.** Every SVG master is hand-authored from the approved mockup and is marked `<!-- v0: engineering master, designer may refine -->`. A designer may later replace `packages/brand/src/geometry.ts` constants or drop in refined SVGs. The pipeline (outline → export → check) stays the same.
- Disk budget: total new `node_modules` growth under 60 MB, and no new Playwright or browser download in this phase.
- Workspace: add `packages/*` to `pnpm-workspace.yaml`. Packages are named `@mudarris/tokens` and `@mudarris/brand`, and both are `private: true`.

## Review Focus

1. **Arabic shaping of the wordmark.** If «مدرس» is shaped without the Arabic features, the letters come out isolated (م د ر س). The wordmark test asserts the glyph ids differ from the isolated forms, i.e. that `init`/`medi`/`fina` were applied (Task 8).
2. **Shadda outline at the cusps.** The shadda path has two sharp cusps, at (42,56) and (54,56). A naive normal-offset outline self-intersects there and renders with holes under the even-odd fill rule. The outliner test renders the result and asserts no interior holes (Task 6).
3. **Dark mode drift.** A widget or HTML element can hard-code a light colour and turn invisible on onyx. The golden tests run each component in both modes, and the sheet lint forbids raw hex outside `tokens.css` (Tasks 5, 10).
4. **Adaptive icon safe zone.** Android masks the adaptive icon to a circle or squircle. If the shadda extends past the 66/108 safe zone, it gets clipped on some launchers. The export test checks the foreground's non-transparent bbox (Task 9).
5. **Small sizes.** At 16 px the hairline border and the gradient turn to mush. The favicon uses a dedicated simplified master (no hairline, solid `#D9B46A`), and a test asserts the 16 px PNG has a visible mark (Task 9).

---

## File Structure

```
pnpm-workspace.yaml                       (modify: add packages/*)
.github/workflows/design.yml              (create: tokens + brand + flutter checks)
packages/tokens/
  package.json  tsconfig.json
  tokens.json                             source of truth
  tokens.schema.json                      JSON schema (ajv)
  scripts/build.ts                        entry: writes all outputs
  scripts/emit-css.ts  scripts/emit-ts.ts  scripts/emit-dart.ts
  src/contrast.ts                         WCAG ratio helper
  dist/tokens.css  dist/tokens.ts         (generated, committed)
  test/*.test.ts
packages/mudarris_design/                 Flutter package
  pubspec.yaml  analysis_options.yaml
  lib/mudarris_design.dart                barrel
  lib/src/tokens.g.dart                   (generated)
  lib/src/theme.dart                      MdTheme.light()/dark()
  lib/src/md_colors.dart                  ThemeExtension<MdColors>
  lib/src/widgets/*.dart                  components
  fonts/ElMessiri-*.ttf fonts/IBMPlexSansArabic-*.ttf fonts/OFL-*.txt
  test/theme_test.dart  test/rtl_lint_test.dart
  test/goldens/component_sheet_test.dart  test/goldens/*.png
packages/brand/
  package.json  tsconfig.json
  src/geometry.ts                         hand-authored paths + constants
  src/outline.ts                          stroke → filled polygon outline
  src/shape.ts                            HarfBuzz shaping → glyph paths
  src/svg.ts                              SVG document builders
  src/raster.ts                           resvg PNG + ICO writer
  scripts/build.ts  scripts/check.ts
  assets/svg/*.svg  assets/png/*.png  assets/favicon.ico  assets/manifest.json  (generated)
  test/*.test.ts
docs/brand/
  components.html                         component sheet (light + dark)
  screens/*.html  screens/index.html      key screens + gallery
  assets/                                 copies of tokens.css, fonts, brand SVGs (synced by build)
```

---

### Task 1: Tokens source, schema and contrast tests

**Files:**
- Modify: `pnpm-workspace.yaml` (add `  - packages/*`)
- Create: `packages/tokens/package.json`, `tsconfig.json`, `tokens.json`, `tokens.schema.json`, `src/contrast.ts`
- Test: `packages/tokens/test/tokens.test.ts`

**Interfaces:**
- Produces: `tokens.json` with top-level keys `color`, `gradient`, `brand`, `font`, `type`, `radius`, `space`, `shadow`, `motion` and `teacherAccents`. Also `contrastRatio(fg: string, bg: string): number` in `src/contrast.ts`.
- Exact values:
  - `brand`: `onyx #0A0A0B`, `onyx2 #161618`, `ivory #FAF7F0`, `paper #FFFFFF`, `hairline #ECE6DA`, `muted #77716A`, `goldSolid #C9A45C`, `champagneLight #F6E7C1`, `champagne #D9B46A`, `champagneDeep #A67C34`, `ok #2F7D5B`, `brick #B5542F`.
  - `color.light`:
    - `bg #FAF7F0`, `surface #FFFFFF`, `surfaceRaised #FFFFFF`, `surfaceInverse #0A0A0B`, `onSurfaceInverse #F3E9D2`;
    - `text #0A0A0B`, `textMuted #77716A`, `hairline #ECE6DA`;
    - `gold #C9A45C`, `goldText #8A6A2C`, `onGold #1A1408`;
    - `ok #2F7D5B`, `okSoft #EEF6F1`, `warn #B5542F`, `warnSoft #FDF5F1`;
    - `focus #A67C34`, `scrim #0A0A0B99`.
  - `color.dark`:
    - `bg #0A0A0B`, `surface #141416`, `surfaceRaised #161618`, `surfaceInverse #FAF7F0`, `onSurfaceInverse #0A0A0B`;
    - `text #F3E9D2`, `textMuted #A9A196`, `hairline #242427`;
    - `gold #D9B46A`, `goldText #F1DDAE`, `onGold #1A1408`;
    - `ok #9FD3B5`, `okSoft #1D2A22`, `warn #E39A7A`, `warnSoft #2A1D18`;
    - `focus #F1DDAE`, `scrim #000000B3`.
  - `gradient`:
    - `champagne {angle:135, stops:[["#F6E7C1",0],["#D9B46A",0.45],["#A67C34",1]]}`
    - `progress {angle:90, stops:[["#A67C34",0],["#F1DDAE",1]]}`
    - `onyxRadial {cx:0.3, cy:0.2, r:1, stops:[["#26262A",0],["#0A0A0B",1]]}`
  - `font`: `display {family:"El Messiri", weights:[600,700]}`, `ui {family:"IBM Plex Sans Arabic", weights:[300,400,500,600,700]}`.
  - `type` (size px / line-height / weight / font):
    - `displayXl 40/1.2/700/display`, `displayL 34/1.2/700/display`, `titleL 22/1.3/700/display`, `titleM 16/1.4/700/display`;
    - `bodyL 16/1.7/400/ui`, `body 15/1.6/400/ui`, `bodyStrong 15/1.6/600/ui`, `bodyS 13/1.6/400/ui`;
    - `caption 12/1.5/400/ui`, `label 11/1.4/500/ui`.
  - `radius`: `xs 6`, `sm 10`, `md 14`, `lg 16`, `xl 20`, `xxl 28`, `pill 999`.
  - `space`: `0 0`, `1 4`, `2 8`, `3 12`, `4 16`, `5 20`, `6 24`, `8 32`, `10 40`, `12 48`, `16 64`.
  - `shadow`: `card "0 1px 2px #0A0A0B0A"`, `raised "0 20px 50px #00000040"`.
  - `motion`: `fast 120`, `base 200`, `slow 320` (ms), `easing [0.2,0,0,1]`.
  - `teacherAccents` (key → `{color, on}`). The keys are also the API enum in Phase 5:
    - `champagne {#C9A45C, #0A0A0B}`, `sapphire {#2B4C8C, #FFFFFF}`, `emerald {#1F6B52, #FFFFFF}`, `ruby {#9E2B3A, #FFFFFF}`;
    - `amethyst {#5B3F8C, #FFFFFF}`, `teal {#1D6F78, #FFFFFF}`, `copper {#A8613A, #FFFFFF}`, `graphite {#3A3A3F, #FFFFFF}`.

- [ ] **Step 1: Write the failing tests** in `test/tokens.test.ts`:
  - `schema valid`: ajv validates `tokens.json` against `tokens.schema.json`. Hex values match `^#[0-9A-F]{6}([0-9A-F]{2})?$`, uppercase.
  - `spec palette verbatim`: `brand` equals the 12 values above exactly.
  - `light and dark have identical key sets`.
  - `contrast`:
    - for mode in [light, dark]: `contrastRatio(text,bg)≥4.5`, `contrastRatio(textMuted,bg)≥4.5`, `contrastRatio(textMuted,surface)≥4.5`, `contrastRatio(onGold,gold)≥4.5`, `contrastRatio(ok,okSoft)≥4.5`, `contrastRatio(warn,warnSoft)≥4.5`, `contrastRatio(goldText,surface)≥4.5`;
    - for each accent: `contrastRatio(on,color)≥4.5`.
  - `contrastRatio('#77716A','#FAF7F0')` rounds to `4.51`, and `contrastRatio('#000000','#FFFFFF')` = `21`.
- [ ] **Step 2: Run** `pnpm -C packages/tokens test`. Expected: FAIL (`tokens.json` not found).
- [ ] **Step 3: Implement** `tokens.json`, the schema, and `contrastRatio` (WCAG relative luminance with the 0.03928 threshold; alpha channels ignored).
- [ ] **Step 4: Run** `pnpm -C packages/tokens test`. Expected: PASS. If a derived soft fill fails, lighten that soft fill only and add a `$comment`.
- [ ] **Step 5: Commit** `feat(tokens): design token source with contrast tests`.

### Task 2: CSS / Tailwind v4 and TS emitters

**Files:**
- Create: `packages/tokens/scripts/build.ts`, `scripts/emit-css.ts`, `scripts/emit-ts.ts`
- Generated: `packages/tokens/dist/tokens.css`, `dist/tokens.ts`
- Test: `packages/tokens/test/emit-css.test.ts`

**Interfaces:**
- Consumes: `tokens.json` (Task 1).
- Produces:
  - `emitCss(t: Tokens): string` and `emitTs(t: Tokens): string`.
  - `package.json` scripts: `build` = `tsx scripts/build.ts`, `check` = `tsx scripts/build.ts --check` (exit 1 and print the differing file on mismatch).
  - Exports `"./tokens.css": "./dist/tokens.css"` and `".": "./dist/tokens.ts"`.
- CSS contract (the web app relies on these exact names):
  - `:root { --md-<colorKey>: <light>; ... }`, with kebab-case keys (`--md-text-muted`, `--md-surface-inverse`).
  - `@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { ...dark } }` and `:root[data-theme="dark"] { ...dark }`.
  - `--md-gradient-champagne: linear-gradient(135deg, #F6E7C1 0%, #D9B46A 45%, #A67C34 100%)`.
  - `--md-radius-*`, `--md-space-*`, `--md-shadow-*`.
  - `--md-font-display: "El Messiri", serif` and `--md-font-ui: "IBM Plex Sans Arabic", system-ui, sans-serif`.
  - `[data-accent="<key>"] { --md-accent: <color>; --md-on-accent: <on>; }` for the 8 accents.
  - A Tailwind v4 block: `@theme inline { --color-bg: var(--md-bg); --color-surface: var(--md-surface); ... --color-accent: var(--md-accent); --radius-card: var(--md-radius-lg); --font-display: var(--md-font-display); --font-ui: var(--md-font-ui); }`. This gives utilities like `bg-surface`, `text-text-muted`, `rounded-card` and `font-display`.
  - Type scale as classes: `.md-type-<key> { font-family; font-size; line-height; font-weight }`.

- [ ] **Step 1: Write failing tests:**
  - `emitCss(tokens)` contains `--md-bg: #FAF7F0;`, the dark media block contains `--md-bg: #0A0A0B;`, and it contains `--md-gradient-champagne: linear-gradient(135deg, #F6E7C1 0%, #D9B46A 45%, #A67C34 100%)`, `[data-accent="sapphire"]`, `@theme inline` and `.md-type-display-xl`.
  - Snapshot: `emitCss` is byte-identical across two calls.
  - `emitTs` exports `tokens` `as const`, with `tokens.brand.onyx === '#0A0A0B'`.
- [ ] **Step 2: Run** `pnpm -C packages/tokens test`. Expected: FAIL.
- [ ] **Step 3: Implement** the emitters and `build.ts`. Each output file starts with `/* generated by @mudarris/tokens — do not edit */`.
- [ ] **Step 4: Run** `pnpm -C packages/tokens build && pnpm -C packages/tokens check && pnpm -C packages/tokens test`. Expected: PASS, and `check` prints `tokens: up to date`.
- [ ] **Step 5: Commit** `feat(tokens): css/tailwind and ts outputs`.

### Task 3: Dart emitter and CI workflow

**Files:**
- Create: `packages/tokens/scripts/emit-dart.ts`, `.github/workflows/design.yml`
- Generated: `packages/mudarris_design/lib/src/tokens.g.dart`
- Test: `packages/tokens/test/emit-dart.test.ts`

**Interfaces:**
- Produces: `emitDart(t: Tokens): string`. The generated Dart API (Task 4 builds on it):
  - `abstract final class MdPalette { static const onyx = Color(0xFF0A0A0B); ... }` for the `brand` keys.
  - `final class MdColorSet { const MdColorSet({required this.bg, ...}); final Color bg; ... }` plus `const mdLight = MdColorSet(...)` and `const mdDark = MdColorSet(...)`. The field names are the camelCase `color.*` keys.
  - `abstract final class MdGradients { static const champagne = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [...], stops: [0, 0.45, 1]); static const progress = ...; static const onyxRadial = RadialGradient(center: Alignment(-0.4, -0.6), radius: 1, ...); }`. The center maps cx/cy from 0..1 to -1..1. These are the only `Alignment` uses allowed (non-directional on purpose).
  - `abstract final class MdRadius { static const xs = 6.0; ... pill = 999.0; }`, `MdSpace { s0..s16 }`, `MdMotion { fast = Duration(milliseconds: 120) ...; easing = Cubic(0.2, 0, 0, 1) }`.
  - `abstract final class MdType { static const displayXl = TextStyle(fontFamily: 'ElMessiri', fontSize: 40, height: 1.2, fontWeight: FontWeight.w700); ... }`. The font family names are `ElMessiri` and `IBMPlexSansArabic` (pubspec family names).
  - `enum MdAccent { champagne(Color(0xFFC9A45C), Color(0xFF0A0A0B)), ...; const MdAccent(this.color, this.on); final Color color; final Color on; }`.
- `design.yml`: on push and pull_request with paths `packages/**` and `docs/brand/**`. Jobs:
  - `node` runs `pnpm install --frozen-lockfile`, `pnpm -C packages/tokens test`, `pnpm -C packages/tokens check`, `pnpm -C packages/brand test` and `pnpm -C packages/brand check`.
  - `flutter` uses `subosito/flutter-action@v2` with `flutter-version: 3.38.9` and runs `flutter pub get` and `flutter test` in `packages/mudarris_design`.

- [ ] **Step 1: Write failing tests:** `emitDart` contains `static const onyx = Color(0xFF0A0A0B);`, `stops: [0, 0.45, 1]`, `copper(Color(0xFFA8613A), Color(0xFFFFFFFF))` and `fontFamily: 'ElMessiri'`. The `#0A0A0B99` scrim maps to `Color(0x990A0A0B)`, so ARGB alpha is moved to the front.
- [ ] **Step 2: Run** the test. Expected: FAIL.
- [ ] **Step 3: Implement** `emitDart` and wire it into `build.ts` (the output path is `../mudarris_design/lib/src/tokens.g.dart`). The header is `// GENERATED by @mudarris/tokens — do not edit.`
- [ ] **Step 4: Run** `pnpm -C packages/tokens build && pnpm -C packages/tokens test`. Expected: PASS. The `flutter analyze` run is deferred to Task 4, because the package does not exist yet.
- [ ] **Step 5: Commit** `feat(tokens): dart output and design CI`.

### Task 4: Flutter `mudarris_design` package: fonts and ThemeData

**Files:**
- Create: `packages/mudarris_design/pubspec.yaml`, `analysis_options.yaml`, `lib/mudarris_design.dart`, `lib/src/md_colors.dart`, `lib/src/theme.dart`, `fonts/*`
- Test: `packages/mudarris_design/test/theme_test.dart`, `test/rtl_lint_test.dart`

**Interfaces:**
- Consumes: `tokens.g.dart` (Task 3).
- Produces:
  - `pubspec.yaml`: `name: mudarris_design`, `publish_to: none`, `environment: sdk: ^3.10.0, flutter: ">=3.38.0"`, no runtime dependencies beyond `flutter`. Fonts:
    - `ElMessiri`: `fonts/ElMessiri-SemiBold.ttf` (600) and `fonts/ElMessiri-Bold.ttf` (700);
    - `IBMPlexSansArabic`: Light 300, Regular 400, Medium 500, SemiBold 600 and Bold 700.
  - `class MdColors extends ThemeExtension<MdColors>` wraps `MdColorSet`, has a `lerp`, and is accessed with `MdColors.of(BuildContext)`.
  - `abstract final class MdTheme { static ThemeData light({MdAccent? accent}); static ThemeData dark({MdAccent? accent}); }`:
    - `useMaterial3: true` and `fontFamily: 'IBMPlexSansArabic'`;
    - `colorScheme` maps `primary` = gold, `onPrimary` = onGold, `surface` = surface, `onSurface` = text, `outlineVariant` = hairline and `error` = warn;
    - `scaffoldBackgroundColor` = bg;
    - `textTheme` maps `displayLarge` to `MdType.displayXl`, `headlineMedium` to `displayL`, `titleLarge` to `titleL`, `titleMedium` to `titleM`, `bodyLarge` to `bodyL`, `bodyMedium` to `body`, `bodySmall` to `bodyS` and `labelSmall` to `label`;
    - `cardTheme` radius `MdRadius.lg` with a 1 px hairline border and elevation 0;
    - `inputDecorationTheme` radius `MdRadius.md` with a hairline border and a 1.5 px focus border;
    - `filledButtonTheme`: gold background, onGold text, radius `MdRadius.md`, height 48;
    - `extensions: [MdColors(...)]`.
  - When `accent` is passed, the theme overrides `colorScheme.secondary` and the `MdColors.accent`/`onAccent` fields; gold stays the primary. This is the hook the Family app uses for per-teacher branding (spec §8b).

- [ ] **Step 1: Write failing tests** in `theme_test.dart`:
  - `MdTheme.light().scaffoldBackgroundColor == const Color(0xFFFAF7F0)`;
  - `MdTheme.dark().scaffoldBackgroundColor == const Color(0xFF0A0A0B)`;
  - `MdTheme.light().colorScheme.primary == const Color(0xFFC9A45C)`;
  - `MdTheme.light(accent: MdAccent.sapphire).extension<MdColors>()!.accent == const Color(0xFF2B4C8C)`;
  - `textTheme.displayLarge!.fontFamily == 'ElMessiri'`;
  - `MdColors.lerp` at t=1 returns the target.

  In `rtl_lint_test.dart`: read every `lib/**/*.dart` except `tokens.g.dart`, and expect no match for `EdgeInsets\.only\(\s*(left|right)|Alignment\.(centerLeft|centerRight|topLeft|topRight|bottomLeft|bottomRight)|TextAlign\.(left|right)|Positioned\(\s*(left|right)`.
- [ ] **Step 2: Run** `cd packages/mudarris_design && flutter test`. Expected: FAIL.
- [ ] **Step 3: Implement** `pubspec.yaml`, the fonts with their OFL files, `MdColors` and `MdTheme`.
- [ ] **Step 4: Run** `flutter analyze && flutter test`. Expected: no issues, all pass.
- [ ] **Step 5: Commit** `feat(design): flutter theme package with bundled fonts`.

### Task 5: Flutter components and golden component sheet

**Files:**
- Create in `packages/mudarris_design/lib/src/widgets/`: `md_button.dart`, `md_text_field.dart`, `md_card.dart`, `md_stat_card.dart`, `md_list_row.dart`, `md_pill.dart`, `md_bottom_nav.dart`, `md_dialog.dart`, `md_empty_state.dart`, `md_gold_text.dart`, `md_shadda_mark.dart`
- Test: `packages/mudarris_design/test/widgets_test.dart`, `test/goldens/component_sheet_test.dart`, `test/goldens/component_sheet_{light,dark}.png`

**Interfaces:**
- Consumes: `MdTheme`, `MdColors`, `MdGradients` and `MdType`.
- Produces (the exact public constructors used by Phases 3 and 4):
  - `MdButton({required String label, VoidCallback? onPressed, MdButtonKind kind = MdButtonKind.primary, IconData? icon, bool loading = false, bool expand = false})`, with `enum MdButtonKind { primary, secondary, ghost, danger }`.
    - primary: gold fill and onGold text;
    - secondary: onyx fill (light) or ivory fill (dark);
    - ghost: transparent with a hairline border;
    - danger: warn text on warnSoft.
    - Disabled is at 40% opacity. `loading` replaces the label with an 18 px progress indicator and keeps the width.
  - `MdTextField({required String label, TextEditingController? controller, String? hint, String? error, TextInputType? keyboardType, bool obscure = false, Widget? suffix})`.
  - `MdCard({required Widget child, EdgeInsetsDirectional padding = const EdgeInsetsDirectional.all(16), bool inverse = false, VoidCallback? onTap})`. `inverse` gives an onyx card (the collection hero in `ui-direction.html`).
  - `MdStatCard({required String caption, required String value, String? badge, double? progress, String? footerStart, String? footerEnd})`. The value is drawn with `MdGoldText` at `MdType.displayL`, and the progress bar uses `MdGradients.progress`.
  - `MdGoldText(String text, {TextStyle? style})` paints the champagne gradient through `ShaderMask`.
  - `MdListRow({required String title, String? subtitle, Widget? trailing, Widget? leading, VoidCallback? onTap})`.
  - `MdPill({required String label, MdPillTone tone = MdPillTone.neutral})`, with `enum MdPillTone { neutral, ok, warn, gold, goldOutline, inverse }`.
  - `MdBottomNav({required List<MdNavItem> items, required int index, required ValueChanged<int> onChanged})` and `MdNavItem({required IconData icon, required String label})`. The active item is gold in dark mode and onyx in light, with a 4 px dot.
  - `Future<T?> showMdDialog<T>(BuildContext, {required String title, String? body, required List<MdButton> actions})`.
  - `MdEmptyState({required String title, String? body, Widget? action})` uses `MdShaddaMark(size: 48)` as the illustration.
  - `MdShaddaMark({double size = 24, bool gradient = true})` uses a `CustomPainter` with the outlined shadda path data from `packages/brand` (Task 6 output constant `SHADDA_OUTLINE_D`). The Dart literal is copied in via `emit-dart.ts`: Task 7 adds `const mdShaddaPath = '<d>'` to `tokens.g.dart`, and until then the mark draws a placeholder circle.

- [ ] **Step 1: Write failing widget tests:**
  - `MdButton(loading:true)` shows a `CircularProgressIndicator` and no label text, and its width equals the non-loading width.
  - A `MdButton` with `onPressed:null` does not call back on tap.
  - Under `Directionality(textDirection: TextDirection.rtl)`, `MdListRow.trailing`'s dx is less than the title's dx (trailing sits on the left in RTL).
  - `MdPill(tone: ok)` text colour == `mdLight.ok`.
  - `MdBottomNav` taps call `onChanged(2)`.
- [ ] **Step 2: Write the golden test** `component_sheet_test.dart`.
  - It loads the bundled fonts with `FontLoader` (both families, all weights) before pumping.
  - It renders a 390×1600 `ComponentSheet` (a test-only widget in the test file) holding every component and state: the button kinds × enabled/disabled/loading, a field with and without an error, a card and an inverse card, a stat card, three list rows, every pill tone, the bottom nav, a dialog body and an empty state.
  - It runs under `MdTheme.light()` and `MdTheme.dark()` in RTL, and calls `expectLater(find.byType(ComponentSheet), matchesGoldenFile('component_sheet_light.png'))` and the same for dark.
- [ ] **Step 3: Run** `flutter test`. Expected: FAIL (widgets missing).
- [ ] **Step 4: Implement** the widgets.
- [ ] **Step 5: Run** `flutter test --update-goldens`, then `flutter test`. Expected: PASS. Open both PNGs and check them against `docs/brand/ui-direction.html` (ivory or onyx surfaces, gold only on primary/active/key numbers).
- [ ] **Step 6: Commit** `feat(design): core components with light/dark goldens`.

### Task 6: Brand geometry and stroke outliner

**Files:**
- Create: `packages/brand/package.json`, `tsconfig.json`, `src/geometry.ts`, `src/outline.ts`
- Test: `packages/brand/test/outline.test.ts`

**Interfaces:**
- Produces:
  - `geometry.ts` constants, hand-authored from `logo-c-colors.html` option 1, in a 100×100 icon space:
    - `SHADDA_D = 'M27 58 C33 43,40 43,42 56 C44 43,52 43,54 56 C56 43,64 41,73 49'`, `SHADDA_STROKE = 7`;
    - `SQUIRCLE = {x:2, y:2, w:96, h:96, r:24}`, `HAIRLINE = {inset:0.5, width:1, opacity:0.35}`;
    - `WORDMARK_SHADDA_D = 'M4 24 C10 8,16 8,18 22 C20 8,28 8,30 22 C32 8,40 6,56 14'` (60×30 space), `WORDMARK_SHADDA_STROKE = 5`;
    - `SAFE_ZONE = 66/108`.
  - `outlineStroke(d: string, width: number, opts?: {tolerance?: number}): string` returns a filled path (`M…L…Z`, fill-rule nonzero) equal to the round-capped, round-joined stroke of `d`. Algorithm:
    - split `d` into cubic segments;
    - for each segment, sample every `tolerance` (default 0.25 units) with `svg-path-properties`;
    - offset ±width/2 along the normal to form a closed ribbon polygon;
    - add a circle polygon (48 vertices) of radius width/2 at every segment endpoint (these act as caps and joins);
    - union everything with `polygon-clipping`;
    - simplify collinear points (angle < 0.5°) and round to 2 decimals.
  - `pathBBox(d: string): {x:number,y:number,w:number,h:number}`.

- [ ] **Step 1: Write failing tests:**
  - `outlineStroke('M0 0 L10 0', 2)` has bbox ≈ `{x:-1,y:-1,w:12,h:2}` (±0.05).
  - `outlineStroke(SHADDA_D, SHADDA_STROKE)` produces exactly one outer ring and no holes (parse the output into rings, count them, and check winding).
  - The outline bbox equals the stroke bbox from `resvg` rendering `SHADDA_D` with `stroke-width=7` at 10× scale, within 1 px.
  - The output contains no `NaN` and every number has at most 2 decimals.
  - Same input gives byte-identical output.
- [ ] **Step 2: Run** `pnpm -C packages/brand test`. Expected: FAIL.
- [ ] **Step 3: Implement** `geometry.ts` and `outline.ts`.
- [ ] **Step 4: Run** the tests. Expected: PASS.
- [ ] **Step 5: Commit** `feat(brand): logo geometry and stroke outliner`.

### Task 7: Icon SVG set

**Files:**
- Create: `packages/brand/src/svg.ts`, `scripts/build.ts`, `scripts/check.ts`
- Generated in `packages/brand/assets/svg/`:
  - `icon.svg` (full app icon);
  - `icon-mono-dark.svg` (onyx mark on transparent) and `icon-mono-light.svg` (ivory mark);
  - `favicon.svg` (simplified);
  - `adaptive-foreground.svg`, `adaptive-background.svg` and `adaptive-monochrome.svg`;
  - `shadda-gold.svg` (mark alone).
- Test: `packages/brand/test/icons.test.ts`

**Interfaces:**
- Consumes: `outlineStroke`, `SHADDA_D`, `SQUIRCLE`, `HAIRLINE`.
- Produces: `buildIcons(): Record<string,string>` (filename → SVG text). Every file:
  - starts with `<svg xmlns="http://www.w3.org/2000/svg" viewBox="…">` and the designer comment;
  - has gradients inline in `<defs>` with ids prefixed `mdr-`;
  - has `role="img"` and `aria-label="مدرّس"`.

  Specifics:
  - `icon.svg`, viewBox `0 0 100 100`:
    - the squircle fill is `onyxRadial`;
    - the hairline is a filled ring: the outer rounded rect minus the inner rect inset by 1, fill-rule evenodd, filled with `url(#mdr-champ)`, fill-opacity 0.35. It is a fill, not a stroke;
    - the shadda outline is filled with `url(#mdr-champ)`.
  - `favicon.svg`, viewBox `0 0 32 32`: an onyx rounded square r=7, and the shadda outline scaled to fit 70% width, centred, solid `#D9B46A`, with no hairline. It has a `@media (prefers-color-scheme)`-free design (works on both browser chromes).
  - `adaptive-foreground.svg`, viewBox `0 0 108 108`: the shadda only, its outline bbox width = 54 (fits inside the 66 safe zone), centred at (54,54), gradient fill. `adaptive-background.svg` is a full-bleed `onyxRadial`. `adaptive-monochrome.svg` is the foreground in `#000000`.
  - Each mono variant is the shadda plus the squircle outline-ring in one colour.
- `scripts/build.ts` writes every SVG, and `scripts/check.ts` regenerates into memory and diffs against `assets/`. The `package.json` scripts are `build`, `check` and `test`.
- Task 3 follow-up: `emit-dart.ts` also emits `const mdShaddaPath = '<adaptive outline d at 100-space>'` (it reads `packages/brand/assets/svg/shadda-gold.svg`'s single path), so `MdShaddaMark` (Task 5) draws the real mark. The goldens are re-run.

- [ ] **Step 1: Write failing tests:**
  - every file under `assets/svg/` matches none of `/<text|<style|@import|<image|<filter|font-family|stroke=|href="http/`;
  - each renders with `new Resvg(svg).render()` without throwing (that is the parse check, so no XML parser dependency);
  - the `adaptive-foreground` path bbox lies inside `[21,21]–[87,87]`;
  - the `icon.svg` gradient stops are exactly `#F6E7C1@0`, `#D9B46A@0.45` and `#A67C34@1`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement** `svg.ts` and the builds, then run `pnpm -C packages/brand build`.
- [ ] **Step 4: Run** `pnpm -C packages/brand test && pnpm -C packages/brand check`. Then run `pnpm -C packages/tokens build` and `flutter test --update-goldens` (the shadda now appears in the empty state), and run `flutter test` again. Expected: all PASS.
- [ ] **Step 5: Commit** `feat(brand): outlined icon set`.

### Task 8: Wordmark (HarfBuzz-shaped, outlined) in light, dark, mono and print

**Files:**
- Create: `packages/brand/src/shape.ts`, `packages/brand/fonts/ElMessiri-Bold.ttf`, `packages/brand/fonts/IBMPlexSansArabic-Light.ttf` (copies of the Task 4 files), the OFL texts
- Generated in `packages/brand/assets/svg/`:
  - `wordmark-dark.svg` (on onyx: ivory letters `#F3E9D2`, gradient shadda, tagline `MUDARRIS` in `#D9B46A`);
  - `wordmark-light.svg` (on ivory: onyx letters, solid `#A67C34` shadda, tagline `#8A6A2C`);
  - `wordmark-mono.svg` (everything `#0A0A0B`);
  - `wordmark-print.svg` (two spot colours: letters `#0A0A0B`, shadda `#A67C34`, no gradient, no transparency);
  - `lockup-horizontal-{light,dark}.svg` (icon + wordmark side by side, RTL order: the icon is on the right).
- Test: `packages/brand/test/wordmark.test.ts`

**Interfaces:**
- Produces:
  - `shapeToPaths(fontPath: string, text: string, sizeUnits: number): {glyphs: {id:number, cluster:number, x:number, d:string}[], advance:number}`. It uses harfbuzzjs: `hb.createBlob`, `createFace`, `createFont`, `createBuffer`, `addText`, `guessSegmentProperties`, `shape` and `font.glyphToPath(id)`. Y is flipped into SVG space.
  - `buildWordmarks(): Record<string,string>`.
  - Rules:
    - The text shaped is `مدرس` (without U+0651). The golden shadda is our own `WORDMARK_SHADDA_D` outline, placed with its bbox centre over the bbox centre of the glyph whose `cluster === 2` (the ر), at 0.48× the glyph's cap height. Its bottom edge sits 6% of the font size above the ر's top.
    - Letters are filled paths. The tagline `MUDARRIS` is set in IBM Plex Sans Arabic Light at 18% of the Arabic size with letter-spacing 0.32 em; each tracked glyph is placed manually from the advances.
    - viewBox is tight to the content plus 8% padding.

- [ ] **Step 1: Write failing tests:**
  - `shapeToPaths(ElMessiriBold, 'مدرس', 1000).glyphs.length === 4`, and the glyph id of `م` differs from the id produced by shaping `م` alone. This proves contextual forms were applied.
  - The cluster order is visual RTL (x increases as the cluster decreases).
  - The shadda bbox centre x is within ±2% of the ر glyph bbox centre x.
  - Every wordmark file passes the Task 7 forbidden-pattern check.
  - `wordmark-print.svg` contains no `linearGradient`, `opacity` or `fill-opacity`, and only the colours `#0A0A0B` and `#A67C34`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement** `shape.ts` and the wordmark builders.
- [ ] **Step 4: Run** `pnpm -C packages/brand build && pnpm -C packages/brand test && pnpm -C packages/brand check`. Expected: PASS. Also open `assets/svg/wordmark-dark.svg` in a browser, compare it side by side with `logo-c-colors.html` option 1, and record the comparison in the commit body.
- [ ] **Step 5: Commit** `feat(brand): outlined wordmark set (light/dark/mono/print)`.

### Task 9: Raster exports: PNG sizes, favicon.ico, Play and adaptive

**Files:**
- Create: `packages/brand/src/raster.ts`
- Generated in `packages/brand/assets/`:
  - `png/icon-{1024,512,192,180,48,32,16}.png`;
  - `png/play-store-512.png` (full square, no rounded corners: Play applies its own mask, so the squircle is replaced by a full-bleed onyxRadial);
  - `png/adaptive-{foreground,background,monochrome}-432.png`;
  - `png/og-default-1200x630.png` (onyx with the centred dark wordmark, for the web's default OG);
  - `favicon.ico` (16, 32 and 48);
  - `manifest.json` (an index of every asset: path, size and sha256).
- Test: `packages/brand/test/raster.test.ts`

**Interfaces:**
- Produces:
  - `renderPng(svg: string, size: {width:number, height?:number}): Buffer` uses `new Resvg(svg, {fitTo:{mode:'width', value}, font:{loadSystemFonts:false}})`.
  - `writeIco(pngs: Buffer[]): Buffer` writes an ICONDIR (reserved 0, type 1, count) and 16-byte ICONDIRENTRYs with PNG payloads (width byte 0 means 256).
  - `manifest.json` shape: `{assets: [{path, bytes, sha256, width?, height?}]}`, sorted by path.
  - `icon-16.png` and `icon-32.png` render from `favicon.svg`; the others render from `icon.svg`.
  - Consumers: Phase 3/4 `flutter_launcher_icons` reads the `adaptive-*-432.png` files and `icon-1024.png`. Phase 5 web copies `favicon.ico`, `favicon.svg`, `icon-180.png` (apple-touch), `icon-192.png`, `icon-512.png` and `og-default-1200x630.png`.

- [ ] **Step 1: Write failing tests:**
  - The PNG IHDR width and height match each filename.
  - `favicon.ico` bytes 0–5 are `00 00 01 00 03 00`.
  - In `adaptive-foreground-432.png`, the bbox of pixels with alpha > 0 lies inside the centred 264×264 square (66/108 × 432).
  - `icon-16.png` has at least 20 pixels whose luminance differs from the background by more than 0.3 (the mark is visible).
  - `play-store-512.png` corner pixel (0,0) has alpha 255 (full bleed).
  - `manifest.json` sha256s match the files.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement** `raster.ts` and add it to `build.ts`.
- [ ] **Step 4: Run** `pnpm -C packages/brand build && pnpm -C packages/brand test && pnpm -C packages/brand check`. Expected: PASS. Check is deterministic, because resvg output is stable for fixed input and the version is pinned exactly in `package.json`, no caret.
- [ ] **Step 5: Commit** `feat(brand): raster exports, favicon.ico, play and adaptive icons`.

### Task 10: HTML component sheet (web side of the tokens)

**Files:**
- Create: `docs/brand/components.html`, `docs/brand/assets/` (copies of `tokens.css`, the TTF fonts loaded via `@font-face`, and the brand SVGs), `packages/brand/scripts/sync-docs.ts` (copies those assets; part of `build`)
- Test: `packages/brand/test/sheet-lint.test.ts`

**Interfaces:**
- Consumes: `packages/tokens/dist/tokens.css` and `packages/brand/assets/svg/*`.
- Produces: one self-contained page (opened from disk, no network).
  - `<html lang="ar" dir="rtl">`.
  - A theme toggle sets `data-theme="light|dark"` on `<html>`.
  - Sections, matching the Flutter sheet in Task 5 with identical labels in Arabic: the logo set; colour swatches with hex and contrast ratio; the type scale; buttons; inputs; cards and the inverse stat card; list rows; pills; bottom nav; dialog; empty state; and the 8 teacher accents applied to a sample teacher header via `data-accent`.
  - Component classes use the `md-` prefix (`md-btn md-btn--primary`, `md-card`, `md-pill md-pill--ok` …). Phase 5 re-implements them as React components with identical class semantics.

- [ ] **Step 1: Write the failing lint test:** `components.html` and `screens/*.html` contain no hex colour literal outside `assets/tokens.css` (`/#[0-9a-fA-F]{3,8}\b/` must not match the HTML file text), no `http://`/`https://` URL, no physical CSS properties (same regex as the Global Constraints RTL lint), and every `<img>` has `alt`.
- [ ] **Step 2: Run.** Expected: FAIL (the file is missing).
- [ ] **Step 3: Implement** the sheet and `sync-docs.ts`.
- [ ] **Step 4: Run** `pnpm -C packages/brand build && pnpm -C packages/brand test`. Expected: PASS. Manually open the page in both themes and confirm visual parity with the Flutter goldens.
- [ ] **Step 5: Commit** `docs(brand): token-driven component sheet`.

### Task 11: Key screen designs for owner approval

**Files:**
- Create in `docs/brand/screens/`: `teacher-home.html`, `student-list.html`, `student-detail.html`, `collect-payment.html`, `attendance-scan.html`, `exam-control.html`, `family-home.html`, `teacher-page.html`, and `index.html` (a gallery linking all eight, each shown in light and dark side by side in 360×780 phone frames; `teacher-page.html` also gets a 1280-wide desktop frame)
- Test: covered by the `sheet-lint.test.ts` glob (Task 10).

**Interfaces:**
- Consumes: the `md-*` classes from Task 10. Copy follows `ui-direction.html` (Egyptian Arabic, Arabic-Indic digits in captions, Latin digits in money and score figures as in the approved mockup).
- Content each screen must show (functional reference = Badawy screens, visual reference = `ui-direction.html`):
  - `teacher-home`: greeting with honorific; inverse stat card «تحصيل الشهر» with gold figure, progress bar, overdue count and remaining amount; «مجموعات النهارده» rows with ok/inverse/goldOutline pills; 4 quick actions; bottom nav (الرئيسية، الطلاب، المجموعات، الفواتير، المزيد).
  - `student-list`: search field, group filter pills, rows with name, group and a status pill (مدفوع / متأخر / جزئي), and an empty state variant.
  - `student-detail`: header card, tabs (الفواتير، الحضور، الامتحانات، الأكواد), invoice rows with partial-payment amounts, and an access-code card (QR placeholder plus a «تدوير الكود» ghost button).
  - `collect-payment`: an amount pad with a gold amount, invoice selector, «تسجيل الدفع» primary button, an offline outbox note pill, and a confirmation dialog.
  - `attendance-scan`: a camera viewport placeholder with a gold corner frame, last-scanned row toast, and present/absent counters.
  - `exam-control`: exam header, a LAN server status pill (ok), the joined-students counter as a stat card, a list of students with their state, and «إنهاء الامتحان» as a danger button.
  - `family-home`: the dark-first version of `ui-direction.html`, with the child switcher, teacher pills, last-exam stat card with sparkline, attendance and homework tiles, an invoice row and a notification row. Teacher accent applied via `data-accent="sapphire"` on the teacher pill only, with the platform frame staying onyx and champagne.
  - `teacher-page`: the public `/<slug>` page (also the Phase 5 visual spec):
    - teacher logo, name and honorific, slogan, subject and grade pills, schedule table, a contact links row (WhatsApp, phone, Facebook, YouTube, TikTok);
    - an «سجّل الآن» primary button in the teacher accent;
    - a footer «صفحة على مدرّس» with the small wordmark.
- [ ] **Step 1: Run** the lint (`pnpm -C packages/brand test`) after creating empty files. Expected: FAIL (missing `alt`, or files incomplete).
- [ ] **Step 2: Implement** the eight screens and the gallery.
- [ ] **Step 3: Run** `pnpm -C packages/brand test`. Expected: PASS.
- [ ] **Step 4: Owner review gate.** Send `docs/brand/screens/index.html` and `docs/brand/components.html` to the owner. Phase 0 exits when the owner approves. Record the approval date in the roadmap row 0 «Status» line (a one-line edit to `docs/superpowers/plans/2026-11-29-mudarris-roadmap.md`). Any requested changes go back into `tokens.json` or `geometry.ts`, never into hand-edited outputs.
- [ ] **Step 5: Commit** `docs(brand): key screen designs (light + dark)`.

---

## Exit checklist (roadmap row 0)

- `packages/brand/assets/`:
  - icon, adaptive foreground/background/monochrome, the Play 512, favicon (ico and svg);
  - the wordmark in light, dark, mono and print, plus the lockups;
  - every file outlined (Task 7 lint).
- `@mudarris/tokens` produces `tokens.css` (Tailwind v4 `@theme`) and `tokens.g.dart` from one `tokens.json`, and `check` is green in CI.
- `mudarris_design` provides the theme and components, with goldens in light and dark.
- `docs/brand/components.html` and `docs/brand/screens/*`: 8 key screens in both modes, approved by the owner.
