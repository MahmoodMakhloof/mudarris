# Task 9 report
Status: DONE. Commit: `build: shared brand launcher icon script`.
Files: tool/flutter/apply_brand_icons.sh, tool/flutter/test/apply_brand_icons_test.sh.
- Phase 0 exports exist (packages/brand/assets/png/icon-1024.png + adaptive-*-432.png), so no interim render was needed; render_interim_icon_test.dart not created.
- Script: copies 4 PNGs to <app>/assets/icon, replaces/appends the flutter_launcher_icons pubspec block (exact brief values), runs `dart run flutter_launcher_icons`. `--variant teacher|family` validated, same mark. `--check` validates sizes via sips, exit 1 with "Phase 0 brand exports missing: <file>".
- Tests (bash): missing dir -> exit 1 + message; real exports -> exit 0; family variant -> exit 0. All PASS. Pubspec rewrite verified idempotently on a fake pubspec (existing block replaced); generator itself not run (no app exists yet; Task 10 invokes it).
- Concern: test overrides the source dir via BRAND_PNG_DIR env (extra to the brief). Icon uses adaptive background from Phase 0 (#0A0A0B per rulings). flutter_launcher_icons dev dep must be added by Task 10.

## Fix round 1
- Pubspec block now replaced in place (appended only if absent), keeps blank lines and column-0 comments; idempotent (tested twice-run diff with trailing comment).
- Added `adaptive_icon_foreground_inset: 0`; regenerated apps/teacher (ic_launcher.xml inset changed; mipmaps unchanged).
- Minors: `--variant` without value and unknown flags exit 2 with usage; `trap` removes tmp; pre-check for flutter_launcher_icons in dev_dependencies (exit 1).
- Tests: bash test PASS (new cases added); flutter test in apps/teacher run.
