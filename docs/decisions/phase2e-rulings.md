# Phase 2e (family reads) — controller rulings and deferred items

Autonomous SDD execution of docs/superpowers/plans/2026-12-01-mudarris-phase2e-family-reads.md, 2026-12-01. Owner to review.

## Rulings
Ruling R1: bad-token 429 fires after the failed lookup (RateLimiter has no peek) — accepted divergence from "before the DB lookup"; lookup is a single indexed SECURITY DEFINER call. — low.
Ruling R2: student with only future pending invoices → subscription state 'none' (not 'paid' with null month) — add truth-table case in Task 6. — low.
Ruling R5: one fix wave = I1 (pre-lookup block check: RateLimiter peek/isBlocked or block flag; test title becomes true), I2 (FAMILY_API nullable lists per section, lastPayment = kind payment only, ETag echo exactly + only from 200s, enum value lists, deviceName 400, one Arabic example, drift test asserts documented non-null keys are non-null live + redeem response keys live), M1 repeatable read on /family/money, M2 wire familyReadsAllowed from tenants.status in the guard's existing withTenant (+ test with a stubbed false), M4 defensive scheduleItems (skip malformed items), M6 rootOf fail-soft (own method/date + warn), R4 exemption anchored on root path (exams/latestExam). — before Phase 4 client — low.

## Deferred / carried
Task 1: minor (carried → Task 7 matrix): tests that bad/unauth requests leave family:dev:* untouched and a staff Bearer JWT on /family/me → 401
Task 1: minor (deferred): ETag interceptor dereferences req.family unguarded; guard order relies on decorator order (fail-closed mitigates); local CLOCK provider vs global
Task 2: complete (7dc13b5..75a4257, review clean); minor (deferred): selectAll on profile; missing-profile 401 + link tie-break untested; import order
Task 3: minor (carried → Task 7 matrix): cross-tenant test for attendance/homework; ETag scope difference on /attendance
Task 3: minor (deferred): leap Feb test; unchecked casts; JS-side sort
Task 4: minor (carried → Task 6): student subscription asserted via HTTP home with deep amount-free walk; doc note that subscription() is scope-safe
Task 4: minor (deferred): rootOf broken-chain throws plain Error (untested)
Task 5: carried → 2c: adapter details (percentage string→number, title/subject, limit/before slicing, essay_pending score null, only via ExamFamilyReads gate); dedicated trend(); sibling-student 404 test with real source
Task 5: minor (deferred): service-side guard blanking scores for non-graded rows; valid before cursor test; detail receives token student assert; before accepts UTC Z only (document)
Task 6: minor (sent to Task 7 implementer): deep amount-free walk on the RICH student's student-scope home; check lastPayment never a refund (fix if so)
Task 6: minor (deferred → 2c): home query budget 10 already at limit before real exams.latest; isolation/structural guards untested
Task 8: carried → final fix wave: FAMILY_API nullability (subscription.month null for 'none', joinDate, exam nullable fields — add per-section nullable list + make drift test check nullability/types where cheap); lastPayment "kind payment only"; echo ETag exactly; enum value lists; redeem deviceName 400; one Arabic example; redeem response keys live check
Final review: With fixes — no privacy/isolation defect; I1 junk-token lookups uncapped per IP (SkipThrottle + post-lookup 429); I2 FAMILY_API carried fixes not applied; M1 /family/money read committed; M2 familyReadsAllowed not wired; M4 schedule jsonb passthrough; M6 rootOf fail-hard.
- FAMILY_API.md rate-limit section: state that a flooded IP can 429 valid tokens for up to a minute; add 403 forbidden to error table when the Phase 6 policy hook flips.
- atLimit fails open on storages without peek (assert Redis storage in e2e).
