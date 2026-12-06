# Advisory review: PR #215, union paint coverage and retried-read wording (CHE-216, CHE-217)

Reviewed commit: `23553dc3`, "mask: count a line painted when painted rects cover it together; retried-read refusals stop saying 'screenshot' (CHE-216, CHE-217) (#215)", 2026-12-05.

Scope: advisory only. It ships nothing and does not stand in for pre-push-review. The cited line numbers are the current tree at origin/main `6f0ac742`; the acceptance allows current-tree lines. After `23553dc3`, `Sources/CheapshotCore/Mask/Masker.swift` gained a 38-line `Scan` block above the reviewed code and `Sources/CheapshotCLI/Runner.swift` gained unrelated ledger and redact changes above the reviewed lines, so the cited numbers are shifted by those additions; the reviewed code itself is identical between `23553dc3` and `6f0ac742`. Builder evidence on this tree: `swift build` passed, and at 2026-12-06T07:39Z to 07:42Z `swift test --filter MaskUnionCoverageTests` ran 11 tests with 0 failures, `swift test --filter MaskGateTests` ran 17 tests with 0 failures, and `swift test --filter MaskRereadTests` ran 42 tests with 0 failures. Those are filtered runs, not the full suite.

## Summary

PR #215 makes two changes. CHE-216 adds `coveredByPaint` (`Sources/CheapshotCore/Mask/Masker.swift:662`) and its rect subtraction helper `minus` (`Masker.swift:686`), then swaps them in at three coverage checks that previously asked whether one painted rect held the box whole (`covered`, `Masker.swift:648`): the reread gate (`Masker.swift:918`), phase 2's added-box filter (`Masker.swift:1056`), and settle's fresh-box filter (`Masker.swift:1090`). A box now counts as painted when the union of the painted rects covers it, with the half pixel of slack taken once off the box, so two overlapping or abutting rects can cover a line that neither holds alone, while a 1 px gap or strip still counts as unpainted. CHE-217 changes wording only: `blankRefusal` (`Masker.swift:731`), the CLI stderr note (`Sources/CheapshotCLI/Runner.swift:694`), the two `--clipboard` messages (`Runner.swift:883`, `Runner.swift:902`), the hook deny reason (`plugin/hooks/cheapshot-read.sh:1177`), and the known-limit text (`site/src/content/docs/claude-code.md:95-101`, `plugin/hooks/cheapshot-read.sh:25-29`, `site/src/content/docs/introduction.mdx:18`). No exit code, status or condition changes.

The new tests are `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift` (11 tests: one-rect equivalence, overlapping and abutting rects, 1 px gaps, thin and sliver boxes, a grid, degenerate and non-finite boxes, and both reread sites), plus wording pins in `Tests/CheapshotCoreTests/MaskGateTests.swift:60-67`, `Tests/CheapshotCLITests/MaskTests.swift:542`, and the `Tests/CheapshotCLITests/LegacyCLI.swift:222` mirror.

Answer to the focus question: the change cannot mask or redact less than main and I found no fail-open path. For a box over 1 px on both axes, `coveredByPaint` asks for exactly what `covered` asked for with one rect; for a box 1 px or thinner on an axis it asks for the whole box, which is stricter; and with several rects it only widens to the union of rects that `paint` actually filled (`Masker.swift:710-727`), so a "covered" answer means those pixels are black. What is missing is test coverage at the two filter call sites and in the new wording, plus one inaccurate sentence in the known-limit docs.

## Correctness risks

1. **No reduction found; the widening is bounded by what was actually painted.** With one painted rect, `coveredByPaint` equals `covered` when the box is over 1 px on both axes: both require paint to cover `box.insetBy(dx: 0.5, dy: 0.5)` (`Masker.swift:648-651` and `Masker.swift:673-675`). On an axis 1 px or thinner it requires the whole box (`Masker.swift:673-675`), which `covered` did not (its half-pixel inflation made a sub-1 px box vacuous), so the new code can only turn "covered" into "uncovered" there, the fail-closed over-paint direction. With several rects it turns "uncovered" into "covered" only when the union covers that same inset span (`Masker.swift:677-680`, `Masker.swift:686-696`), and the rects in that list are exactly the rects `paint` fills (`Masker.swift:710-727`), so a covered box is black. A zero-size box is covered as before (`Masker.swift:663-664`), a non-finite box is never covered (`Masker.swift:663`, pinned at `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift:106-114`), and the two filter sites drop a box only when it is already black (`Masker.swift:1056`, `Masker.swift:1090`). The 0.5 px edge slack and the unpainted padding they leave are the same slack main's single-rect path already left, so no new class of visible pixels.

2. **The new known-limit text is incomplete.** `site/src/content/docs/claude-code.md:95-101` and the hook comment at `plugin/hooks/cheapshot-read.sh:25-29` say the binary retries a non-screenshot image only when the empty first pass took 3 s or more or when the fast recognizer found text the pass missed. A failed fast probe also forces a retry: `checked` re-probes once (`Sources/CheapshotCore/OCR/OCR.swift:279-280`), and `needsRetry` calls `ReadCoverage.isThin` (`OCR.swift:334`), which returns true for a nil probe (`Sources/CheapshotPortable/OCR/ReadCoverage.swift:43-44`). So a photo whose empty pass was fast but whose probe failed twice is retried, and the "only when" sentence understates retries. That is the safe direction (it does not overstate the gap), but the sentence is inaccurate.

3. **The union check does more work per box on a dense page.** `coveredByPaint` cuts the required rect by every painted rect (`Masker.swift:677-680`) and `minus` splits each remaining part into up to four (`Masker.swift:686-696`), so the leftover list can grow with the number of painted rects. `freshBoxes` calls it once per read box per round (`Masker.swift:1090`) with `paintedRects` growing each round (`Masker.swift:1079`). Main's check was a flat scan over painted rects with no fan-out. This is a cost, not a correctness risk; measure on a dense page before changing it.

## Test gaps

1. **The fresh-box filter is pinned only at the helper level.** `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift:13-125` calls `coveredByPaint` and `rereadProvesNothing` directly; no test drives `settle` (`Masker.swift:1071-1109`) with two abutting paint rects and a box read again on the masked copy to show the round no longer repaints it. The symptom named in `CHANGELOG.md:61` (a box painted again every round until mask gave up) is not exercised end to end.

2. **Phase 2's added-box filter is unpinned.** `Masker.swift:1056` is not exercised by any new test. A banded image where a banded box is covered only by the union of phase 1's paint would pin it, and `mask`'s banded path (`Masker.swift:1045-1064`) currently has no such case.

3. **Non-finite, null and zero-area paint rects are untested.** `coveredByPaint` skips them (`Masker.swift:677`), but `MaskUnionCoverageTests.swift:106-114` varies only the box and always passes a finite `all` paint. A NaN, infinite, null or zero-area rect in `painted` is unpinned.

4. **The first-site leg of the differential test pins an invariant that no longer holds in general.** `Tests/CheapshotCoreTests/MaskRereadTests.swift:695-722` asserts `first == main`, where `main` is main's per-rect formula (`MaskRereadTests.swift:713-716`). The first site now uses `coveredByPaint` (`Masker.swift:918`), so with non-empty paint the equality is not guaranteed: it passes on the fixed seed 209 because random pages rarely have a seen box covered only by a union (or a sub-1 px box), and a page that did would fail the assertion. Production does run the first site with paint: the initial reads pass `painted: []` (`Masker.swift:1011`, `Masker.swift:1047`), but on a re-read round with `kind == .all`, `confirmedPasses` judges the banded set at `site: .first` with the caller's `painted` (`Masker.swift:959-960`, fed by `paintedRects` at `Masker.swift:1079-1080`). The union branch is live there, so the test should compare that leg against union coverage rather than main's per-rect formula.

5. **The CLI stderr wording is pinned only by a substring.** `Tests/CheapshotCLITests/RunnerTests.swift:449` checks "no text found after a retry"; nothing asserts that "screenshot" is gone from `Runner.swift:694` or that "(a likely OCR failure)" is present.

6. **The `--clipboard` blank messages have no test.** `Runner.swift:883` and `Runner.swift:902` are not asserted anywhere in `Tests`, so a wording regression there would pass.

7. **The hook deny reason is pinned only loosely.** `plugin/tests/test-hook.sh:846` checks `*"no text"*"retry"*`; nothing asserts the exact new reason at `cheapshot-read.sh:1177` or that "screenshot" is gone. `test-hook.sh:855-859` covers the not-screenshot-like retried deny (CHE-34) but not its wording.

8. **The clipped thin-edge path is tested only inside `coveredByPaint`.** `MaskUnionCoverageTests.swift:71-86` checks slivers with the helper and the reread gate, but not through `clipped` (`Masker.swift:854-858`) plus the fresh-box filter at `Masker.swift:1090`, which is the site where a clipped edge box could otherwise be repainted every round.

## Follow-ups

1. **Add an integration test for the two filter sites.** Drive `settle`/`mask` with two abutting or overlapping paint rects and a re-read box, asserting the box is not added again and the round ends. This pins the CHE-216 symptom at `Masker.swift:1056` and `Masker.swift:1090`, not just the helper.

2. **Add unit tests for non-finite, null and zero-area paint rects**, including `CGRect.nan`, `CGRect.infinite`, `CGRect.null` and a zero-size rect in `painted`, so the skip at `Masker.swift:677` is pinned.

3. **Fix or re-scope the first-site leg of `testTheReReadRuleIsStrictlyStricterThanMains`.** Compare the first-site leg against union coverage, since production runs that site with paint (`Masker.swift:959-960`), rather than passing `painted: []`, which would drop the only randomized coverage of that path, and update the comment at `MaskRereadTests.swift:696`.

4. **Pin the new wording.** Assert "screenshot" is absent and "(a likely OCR failure)" is present in the CLI stderr (`Runner.swift:694`), both `--clipboard` messages (`Runner.swift:883`, `Runner.swift:902`), and the hook deny (`cheapshot-read.sh:1177`).

5. **Correct the known-limit sentence** in `site/src/content/docs/claude-code.md:95-101` and `plugin/hooks/cheapshot-read.sh:25-29` to include the failed-probe retry (`OCR.swift:279-280`, `OCR.swift:334`, `ReadCoverage.swift:43-44`).

6. **Measure `coveredByPaint` on a dense page before optimizing.** If the fan-out at `Masker.swift:677-680` and `Masker.swift:686-696` shows up, merge overlapping leftover rects or cap the list.

## Verdict

**sound with follow-ups.** The change cannot mask or redact less than main and I found no fail-open path: it widens coverage only to the union of pixels that were actually painted, and the thin-box span is stricter than main's. The gaps are test coverage at the two filter sites, the new wording, and non-finite paint rects, plus one inaccurate sentence in the known-limit docs and a latent fragility in the first-site differential test. None of them needs a fix to the shipped code.
