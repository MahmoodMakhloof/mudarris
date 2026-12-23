# Rebrand (2026-12-23): rulings

The owner rejected the Phase 0 identity (black, champagne gold, El Messiri), then a luxury direction, and approved a
clean one with colours that tell things apart and motion. Each ruling ends with what it costs if it is wrong.

- **R-MARK.** The logo is the letter م in a green tile; the word مدرِس is drawn geometry, not a font. Everything is
  generated from `packages/brand/src/geometry.ts`. Cost if wrong: change one file and rebuild.
- **R-NAME.** The name is written مدرِس: a kasra under the ر and no shadda, in the logo, both apps, the website, the admin
  screens and every email. The older plans under `docs/superpowers` keep the spelling they were written with. Searches
  without the kasra are covered by `alternateName` in the structured data. The common noun is written plainly, المدرس.
  Cost if wrong: one path in `geometry.ts` and a find-and-replace.
- **R-COLOUR.** A solid surface is a group or a teacher; a tinted tile is a section (attendance, money, exams, homework,
  messages); green, amber and red are states and always come with a word or an icon. Green is never a group colour, so a
  group is never mistaken for «present» or «paid». Cost if wrong: `packages/tokens/tokens.json`.
- **R-FONT.** One family, Zain (SIL OFL), chosen by the owner from three samples; it replaced IBM Plex Sans Arabic in both
  apps, the website, the shared pictures and the printed student cards. It has three weights: Regular, Bold and ExtraBold.
  It has no arrows and no check mark, so those are icons or drawn. The website serves a smaller copy (`Zain-*-web.woff2`).
  Its figures are wider than Plex's and its words narrower, so the website's headline and hours are sized for it. Cost if
  wrong: `packages/tokens/tokens.json`, the font files and two loaders.
- **R-BANDS.** The apps look like the website: a page opens with a full-width band of one solid colour, large figures on it
  and white paper cards over its edge. Each part of the teacher app keeps one colour everywhere (`sections` in the
  tokens): home green, people blue, attendance and groups cyan, money amber with ink on it, exams violet, homework
  orange, messages pink, settings ink. A page about one group takes the group's colour. In the family app the band and the
  navigation are always the teacher's own colour, and the section colours are blocks inside the page. The widgets are
  `MdBand`, `MdAppBar`, `MdBlock` and `MdStrip` in `packages/mudarris_design`; what sits on a band reads its colours from
  `MdColors.of(context)`, and white paper on a band gives the page's own colours back. Cost if wrong: those widgets.
- **R-ACCENTS.** The teacher accents are renamed and there are nine: green, blue, cyan, violet, pink, orange, brown, navy,
  slate. Migration `0039` maps the stored ones, and the apps still read the old names. Cost if wrong: a mapping.
- **R-MOTION.** Things move to show what changed (the attendance thumb, the money split, a recorded payment's tick) and
  once on arrival; on the website the scenes run while they are watched; reduced motion turns it all off. Cost if wrong: taste.
- **R-DAY.** The owner rejected the first website of this identity and picked this one from three designs: the home page is
  one working day at a centre, from the door at 3:50 to closing at 11:00. Each hour is a full-width band of one solid
  colour with a running clock and the app doing that hour's work; a strip of the hours stays on top. Each feature page
  takes the colour of its hour. Copy in `content/home.ts`, scenes in `components/marketing/day`, styles in
  `components/marketing/marketing.css`. The server sends every scene finished, so the page is whole without scripts and
  still under reduced motion. The people, sums and marks are made up and the page says so. Cost if wrong: these files.
- **R-SHARE.** Home and each feature page have their own picture for shared links (`public/share`), photographed from the
  page's own top band by `scripts/share-images.mjs`; run it again when a top band changes. Cost if wrong: a stale preview.
- **R-SHOTS.** The pictures on the website are the real apps over made-up data, drawn by
  `test/screens/site_shots_test.dart` in each app. Redraw them when those screens change. The site says they are sample data.
  Cost if wrong: an outdated picture.
- **R-CLAIMS.** The site says only what the apps do. No user counts, ratings or testimonials until there are real ones,
  and no trial length while pricing is unpublished. The old line «export your data any time» was removed because no such
  screen exists. Cost if wrong: a weaker page.
- **R-SEO.** Four static pages under `/features` (attendance, payments, exams, family app), each with its own title,
  text and questions, linked from the home page and the footer and listed in the sitemap; structured data for the
  organisation, the app, the questions and the breadcrumbs. `features` was already a reserved address. Cost if wrong: none.
- **R-OLDSHEETS.** `docs/brand/` (the old sheets and mockups) is deleted; it is in the git history. Cost if wrong: restore it.
