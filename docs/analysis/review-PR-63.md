# Review of PR #63: skip the 100k timing cap on the iOS Simulator (CHE-129)

Advisory review of squash commit `6a1a96d3`, merged. Nothing in this document ships code; no
source or test file was changed. Read the commit with `git log -p -1 6a1a96d3` and the current
tree; lines marked "at `6a1a96d3`" are from the commit, all others are from the current tree at ee45fc9c (origin/main has since moved
to cb45f325; current-tree line numbers here are at ee45fc9c).

**Scope.** Whatever the simulator skip does and does not do in
`testBuiltinsFinishFastOnHundredThousandCharacterLines`, and whether it also skips assertions
that are not about timing.

**TLDR:** The simulator skip is narrow. It wraps only the `XCTAssertLessThan` wall-clock
assertion; the liveness suffix check and the key-context OPENAI_KEY check still run
unconditionally on the Simulator. The real gaps: the runaway-regex safety net is gone on iOS
(nil limit instead of a large backstop), and the sibling timing test keeps its 3.0 s simulator
cap.

## Summary

At `6a1a96d3` the 100k-line builtins timing test changed the simulator branch of the wall-clock
limit from `3.0` to `nil` (`Tests/CheapshotPortableTests/RedactorTests.swift:252` at
`6a1a96d3`, now `:275`), making `limit` optional and wrapping the `XCTAssertLessThan` call in
`if let limit` (`:262-263` at `6a1a96d3`, now `:285-287`). The macOS (`2.0`) and Windows (`20.0`)
caps are unchanged (`:256` and `:254` at `6a1a96d3`, now `:279` and `:277`). The commit says the
iOS Simulator ran 6 to 11 s on shapes macOS finishes well under its 2.0 s cap, on three unrelated
PRs, failing on runner noise rather than backtracking, so the 3.0 s cap was dropped ("The iOS
Simulator gets no wall-clock limit (CHE-129)", `:247-249` at `6a1a96d3`, now `:270-273`).

The conditional is narrow on purpose: `elapsed` is still computed and booked into `slowest`
(`:266` at `6a1a96d3`, now `:289`), the suffix liveness check still runs
(`out.hasSuffix("\npassword=[SECRET]")`, `:265` at `6a1a96d3`, now `:288`), and the CS-05 gap 5
key-context OPENAI_KEY check still runs (`:273-275` at `6a1a96d3`, now `:295-298`). The only
assertion skipped on the Simulator is the timing one.

Later commits (`d9ac040d`, `cce23a9f`, `905f6fa9`, `16911e93`, `2f201d00`) touched only the
shapes list inside the same test; the `limit` logic, the simulator branch, the suffix check and
the final key-context check are unchanged since `6a1a96d3`. The F3-era quadratic shapes that took
10 to 16 s are still in the list (`:167-171` at `6a1a96d3`, now `:167-171`), so the test still
exercises the same shapes it did at the commit.

## Correctness risks

1. **The runaway-regex safety net is gone on the Simulator.** The timing assertion was the only
   check that caught a runaway regex on the Simulator. The comment above the limit says the
   caps exist to "catch one while leaving room for slow CI runners" (comment block `:239-249`
   at `6a1a96d3`; the F3 shapes took 10 to 16 s). With `limit: nil`, a quadratic regression on a
   `targetEnvironment(simulator)` build passes silently: the suffix liveness check (`:265` at
   `6a1a96d3`) catches a rule that gives up and redacts nothing after its shape, but it cannot
   tell a 30 s correct run from a 4 s correct run, and it cannot fail on slowness at all.
   Failure scenario: a shape regresses to quadratic on iOS, the macOS and Windows lanes catch it
   and fail, but an `ios-core` run (or a macOS/Windows lane that is skipped) sees nothing and
   the job passes. The net is not absent pipeline-wide, only on `ios-core`. Note that
   `OCRBandingTests` reached a different answer for a similar problem: it kept a 300 s budget on
   the Simulator, reasoning that an unbounded budget could let a slow run reach the job's
   60-minute cap instead of failing here with a named error (`Tests/CheapshotCoreTests/OCRBandingTests.swift:46-51`,
   current tree). The CHE-129 commit does not record that reasoning for the 100k test.

2. **The skip is narrow but unpinned.** Verified at `6a1a96d3` and in the current tree: only the
   `XCTAssertLessThan` is inside `if let limit`. The liveness suffix check (`:288` current),
   the `slowest` bookkeeping and the print (`:289-291` current), and the key-context
   OPENAI_KEY check (`:295-298` current) all run unconditionally. There is no risk of a future
   edit skipping them silently, but no test pins that either (see Test gaps).

3. **The skip does not change what is redacted or painted.** The change is to a test's
   assertion guard only (the diff touches only
   `Tests/CheapshotPortableTests/RedactorTests.swift:239-267` at `6a1a96d3`). `Redactor`, `Layout` and the redaction path are untouched, so the
   change cannot redact or paint less than main. This is the one risk direction the change is
   guaranteed not to move.

## Test gaps

1. **The CHE-129 skip's behavior is not pinned anywhere.** Nothing asserts that `limit` is nil
   on the Simulator and the suffix check still runs, or even that the timing assertion is the
   only guarded line. A future edit that moved the suffix check inside `if let limit`
   (`RedactorTests.swift:285-288`) would silently stop that check on the Simulator only, and no
   test would fail.

2. **The sibling timing test keeps its 3.0 s Simulator cap with no comment explaining the
   asymmetry.** `testCustomRuleAcrossManyFencesIsFast` has `#if os(Windows) 20.0 / #elseif
   targetEnvironment(simulator) 3.0 / #else 2.0` (`:358-364` current, `:336-340` at
   `6a1a96d3`), identical in shape to the removed branch of the 100k test. If the 3.0 s Simulator
   cap is runner noise there too (same lane, same failure class), it will flake the same way
   this PR was filed to fix. If it is intentionally kept, the commit does not say why.

## Follow-ups

1. **Give the Simulator a generous backstop instead of nil.** The 50-minute ios-core job cap (`.github/workflows/ios-core.yml:51`) is the only
   thing that catches a runaway in the current CHE-129 commit; a 300 s backstop (the pattern
   `OCRBandingTests` uses, current tree `OCRBandingTests.swift:46-51`) would fail with a named
   error instead of hanging the job. This addresses correctness risk 1.

2. **Align the sibling timing test's Simulator cap.** Either remove the 3.0 s cap in
   `testCustomRuleAcrossManyFencesIsFast` (current `RedactorTests.swift:359-365`) with the same
   reasoning, or keep it with a comment saying why the 100k test and the fence test differ.
   This addresses test gap 2.

3. **Pin the skip's narrowness.** A comment (or a test that asserts the suffix check runs
   unguarded) on the Simulator branch would close test gap 1. The current tree's
   `RedactorTests.swift:270-288` is the place.

## Verdict

sound with follow-ups

The change is correct and narrow: the Simulator skip wraps only the timing assertion, the
non-timing assertions (the suffix liveness check and the key-context OPENAI_KEY check) still
run unconditionally, the macOS and Windows caps are unchanged, and nothing in the redaction path
moves. The follow-ups are the missing Simulator backstop, the sibling test's unexplained 3.0 s
Simulator cap, and the absence of a pin on the skip's narrowness. None of them changes what is
redacted or painted, and none is a reason to revert.
