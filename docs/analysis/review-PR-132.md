# Advisory review: PR #132, Tokens edge pins (CHE-156)

Reviewed commit: `e3b0681206780c39aac618c9b1bb0368cc196282`, "tests: pin Tokens edge cases: non-positive sizes, downscale, half rounding, graphemes (CHE-156) (#132)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at the pinned commit `2f0e9d37` (CHE-272, #150), and every `file:line` citation below is to that commit. `git diff e3b0681 2f0e9d3` is empty for `Sources/CheapshotPortable/Tokens.swift`, `Tests/CheapshotPortableTests/TokensEdgeTests.swift` and `Tests/CheapshotPortableTests/TokensTests.swift`, and those three files are also unchanged at `81e0e645`, so citations into them hold on current main too. `.github/workflows/ci.yml` and `scripts/check-redact-portable-tests.sh` have changed since `2f0e9d37`: at `81e0e645` the macOS full-suite run is `ci.yml:63`, the Windows non-gating step with `TokensEdgeTests` in its filter is `ci.yml:229-230`, and the script no longer has a fixed class list but reads its suites and floors from the files in `scripts/test-floors/redact-portable/` (`scripts/check-redact-portable-tests.sh:5-7`, `:30`). It is a static read: no build or test was run for it, and every expected value below was recomputed by hand from `Tokens.swift`.

## Summary

PR #132 adds one file, `Tests/CheapshotPortableTests/TokensEdgeTests.swift` (71 lines, four tests), and changes no source. It pins the current output of `Tokens.image` and `Tokens.text` at selected edges: non-positive dimensions, tiny sizes, the 1568 px long-edge downscale, half rounding, and grapheme counting.

The pins do assert exact values, not ranges or properties, and every asserted value matches the implementation as it stands. `Tokens.image` guards on both dimensions at `Sources/CheapshotPortable/Tokens.swift:6`, downscales the long edge at `Tokens.swift:8-9`, and rounds at `Tokens.swift:10`; `Tokens.text` divides a grapheme count by four with a floor of one at `Tokens.swift:14`. I recomputed each expected value against that code and found none wrong. The 0.5 and 2.5 image halves at `Tests/CheapshotPortableTests/TokensEdgeTests.swift:23-24`, the 1.5 and 2.5 text halves at `TokensEdgeTests.swift:47` and `TokensEdgeTests.swift:51`, and the grapheme pins at `TokensEdgeTests.swift:56-69` all hit the values the current code returns.

The weakness is coverage, not accuracy. The file header claims guard rails so "a later refactor cannot quietly start charging more or less than main" (`TokensEdgeTests.swift:4-7`). That is stronger than the pins deliver: the downscale is only pinned on squares and on a far-from-cap aspect pair, the just-below-half and just-above-half boundaries are not pinned, extreme aspect ratios and very large dimensions are not pinned, and several grapheme shapes are not pinned. None of these is a defect in the PR; they are the edges a future refactor can still move without a red test.

## Correctness risks

1. **Rounding-mode pins cover only exact halves, and integer refactors are only partly caught.** `Tokens.swift:10` uses `Double` and `.rounded()` (Swift's default, toNearestOrAwayFromZero). The pins distinguish half-away from half-even only where the fraction is exactly .5: image 0.5 and 2.5 at `TokensEdgeTests.swift:23-24`, text 2.5 at `TokensEdgeTests.swift:51`. Image 1.5 (for example 45x25, 1125/750) is unpinned, and text 0.5 is hidden by the floor at `Tokens.swift:14`, so a switch to half-to-even would pass every pin except the three exact halves. On the integer side, `TokensEdgeTests.swift:35` (3000x1000, 1093) does catch truncating the scaled short edge, which would give 1091, but it does not catch rounding that short edge to an integer, which gives 523 and still 1093. `Tokens.image(width: 5000, height: 999)` is 655 today and 654 if the scaled short edge is rounded to 313; nothing pins it (`Tokens.swift:8-10`).

2. **The downscale pin is square only, and a non-square just over the cap changes the answer.** The comment at `TokensEdgeTests.swift:28-30` is right that `>` against `>=` cannot be told apart at the cap, because the scale is 1.0 there. But the two square pins at `TokensEdgeTests.swift:31-33` do not pin the scale on a non-square just over the cap. `Tokens.image(width: 1568, height: 1569)` is 3276, two below the 1568x1568 pin of 3278 at `TokensEdgeTests.swift:31`, because scaling the 1569 edge shrinks the 1568 edge to about 1567.0006. A refactor that clamps a single over-cap edge instead of scaling both, or that skips downscale when only one edge is over, can keep 3278 on the square pins and change this input (`Tokens.swift:8-9`).

3. **Very large dimensions and overflow are unpinned.** `Tokens.swift:7` converts to `Double` before multiplying, so `Int.max` is safe today. No pin exercises it, so a refactor that computes `width * height` in `Int` before the downscale would trap on `Int.max` with every current test green. `Tokens.image(width: Int.max, height: Int.max)` is 3278 today and `Tokens.image(width: Int.max, height: 1)` is 0; neither is pinned (`TokensEdgeTests.swift:11-36`).

4. **A zero-token image is pinned only for 1x1.** `TokensEdgeTests.swift:18` pins `1x1` to 0, which reads as "tiny images cost nothing". A very wide real image also costs nothing: `Tokens.image(width: 100000, height: 1)` scales the short edge to 0.01568, gives a product of 24.586, and rounds 0.0328 to 0 (`Tokens.swift:8-10`). No pin shows that a non-empty image can return 0 beyond the 1x1 case, so a caller that sums image tokens can still be surprised by an unpinned edge.

5. **The first grapheme pin does not discriminate grapheme counting.** `TokensEdgeTests.swift:56` pins `"cafe"` plus a combining acute at 1, and the comment at `TokensEdgeTests.swift:55` correctly says both counts round to one: 4 graphemes give 1.0 and 5 scalars give 1.25. Only `TokensEdgeTests.swift:60-61` (6 graphemes versus 12 scalars, 2 against 3) and `TokensEdgeTests.swift:68-69` (8 graphemes versus 40 scalars, 2 against 10) actually fail if the count moves off graphemes. A 4-grapheme, 8-scalar string (four `"e"` plus combining acute) gives 1 by grapheme count and 2 by scalar count, and is not pinned.

6. **The grapheme pins depend on the toolchain's Unicode segmentation version.** `TokensEdgeTests.swift:68` asserts `eight.count == 8`, which makes a segmentation change fail loudly, and the combining-acute cases are stable. The ZWJ family sequence at `TokensEdgeTests.swift:65` is stable in current Unicode, but the file pins no flag (two regional indicators), skin-tone modifier, or keycap sequence, so a segmentation change in those shapes would not show here.

## Test gaps

1. **Just below and just above the image half boundary.** `TokensEdgeTests.swift:23-24` pins exactly 375/750 and 1875/750. `Tokens.image(width: 374, height: 1)` is 0.4987 and rounds to 0; `Tokens.image(width: 376, height: 1)` is 0.5013 and rounds to 1. A plain ceiling is already caught (1x1 would give 1 against the pin of 0 at `TokensEdgeTests.swift:18`, and 27x28 would give 2 against 1 at `TokensEdgeTests.swift:20`), so these two inputs only guard against a rounding threshold that drifts near the half, such as an added epsilon or a `>= 0.5` comparison on a value computed in a different order (`Tokens.swift:10`). Low value; listed for completeness.

2. **Image 1.5.** No image pin lands on 1.5. The text suite pins 1.5 at `TokensEdgeTests.swift:47`, but the image path has only 0.5 and 2.5 at `TokensEdgeTests.swift:23-24`, so 45x25 (1125/750) is unpinned (`Tokens.swift:10`).

3. **Non-square just over the cap.** `TokensEdgeTests.swift:31-33` pins only squares, and `TokensEdgeTests.swift:35-36` uses a long edge of 3000, far from the cap. `Tokens.image(width: 1568, height: 1569)` and `Tokens.image(width: 1569, height: 1568)` (both 3276) are unpinned (`Tokens.swift:8-9`).

4. **Extreme aspect ratio.** `TokensEdgeTests.swift:18` pins 1x1 only. `Tokens.image(width: 100000, height: 1)` (0) and `Tokens.image(width: 1568, height: 1)` (2) are unpinned, so the range where a positive image returns 0 is not bounded (`Tokens.swift:8-10`).

5. **Very large dimensions.** `TokensEdgeTests.swift:11-36` never exceeds 3000. `Tokens.image(width: Int.max, height: Int.max)` (3278) and `Tokens.image(width: Int.max, height: 1)` (0) are unpinned, so the overflow-safety of the `Double` route at `Tokens.swift:7-10` has no test.

6. **A discriminating .75 fraction and halves above 2.5.** `TokensEdgeTests.swift:45`, `:47`, `:48` and `:51` pin 1.25, 1.5, 3.0 and 2.5. The only .75 pin is `Tokens.text("abc")` at `TokensEdgeTests.swift:43`, and the floor of one at `Tokens.swift:14` hides it: truncation would give 0, raised to 1. The exact 1.0 case is already pinned by the four-grapheme `"cafe\u{301}"` at `TokensEdgeTests.swift:56` (risk 5). No half above 2.5 is pinned. Seven characters (1.75, so 2, against 1 if truncated), eleven (2.75, so 3) and fourteen (3.5, so 4) are unpinned.

7. **Text at 0.5 is unpinned by construction.** Two characters give 0.5, and `Tokens.swift:14` floors at 1, so `Tokens.text("12")` returns 1 whether 0.5 rounds up or down. The pins at `TokensEdgeTests.swift:41-45` do not include a two-character string, and the lowest discriminating text pin is 1.5 at `TokensEdgeTests.swift:47`. This is a real limit of the floor, not a missing fixture that could distinguish the modes.

8. **Grapheme shapes.** Beyond the combining acute and the ZWJ family at `TokensEdgeTests.swift:56-69`, no pin covers a flag (two regional indicators), a skin-tone modifier, a keycap sequence, a combining-mark-only string, or the 4-grapheme/8-scalar case that would fail under scalar counting (`Tokens.swift:14`).

9. **On Windows the file runs but does not gate.** At the merge, the Windows filter left `TokensEdgeTests` out, so it compiled there but never ran. `2f0e9d3` (CHE-272, #150) added it to the filter at `.github/workflows/ci.yml:172`, but that step is `continue-on-error: true` (`.github/workflows/ci.yml:171`; on current main `ci.yml:229-230`), so a red pin on Windows does not fail the job. The macOS job runs it in the full suite at `.github/workflows/ci.yml:58` (on current main `ci.yml:63`) and does gate.

10. **No suite floor protects the file.** At `2f0e9d37`, `scripts/check-redact-portable-tests.sh:12` filters a fixed class list that does not include `TokensEdgeTests`, and `.github/workflows/ci.yml:58` runs the whole suite without a count. On current main the script reads its suites from `scripts/test-floors/redact-portable/` and macOS calls it with `--log` (`ci.yml:68`); there is no floor file for `TokensEdgeTests`, so the gap stands. If the file is deleted or renamed, CI stays green and the guard rails are gone with no red step.

## Follow-ups

1. **Add the discriminating pins** named in gaps 1, 2, 3, 4, 5, 6 and 8: 374x1 and 376x1, 45x25, 1568x1569 and 1569x1568, 100000x1 and 1568x1, `Int.max` pairs, 7, 11 and 14 characters, and a 4-grapheme/8-scalar or flag string. They are cheap and they close the "cannot quietly move" claim in the header at `TokensEdgeTests.swift:4-7`.

2. **Done on main for the Windows filter.** `2f0e9d3` (CHE-272, #150) added `TokensEdgeTests` to `.github/workflows/ci.yml:172`. Making that step gate is a separate decision for the whole layout, token and ledger group, not for this file.

3. **Decide whether a zero-token image is intended.** `Tokens.image(width: 1, height: 1)` and `Tokens.image(width: 100000, height: 1)` both return 0 (`Tokens.swift:6-10`, `TokensEdgeTests.swift:18`). If the lane sums image tokens and expects a positive cost per image, the image path needs a floor like the text path, and the pins should say which behavior is wanted.

4. **Pin the fractional short edge before any integer rewrite.** If `Tokens.image` is ever rewritten to integer math, `Tokens.image(width: 5000, height: 999)` (655 today, 654 if the short edge is rounded to an integer) is the case that separates the two, and no current pin does (`Tokens.swift:8-10`).

5. **Give the file a suite floor.** A deleted `TokensEdgeTests.swift` leaves CI green today (gap 10), which defeats the purpose of a guard rail. On current main there is no class list to add it to: the floors are one file per suite in `scripts/test-floors/redact-portable/`, which is scoped to the redact suites, so the fix is either a floor file there (stretching that scope) or a separate floor set for the token and layout suites.

## Verdict

sound with follow-ups.

The pins are exact, and every asserted value matches the implementation at `Sources/CheapshotPortable/Tokens.swift:5-14`. Nothing here is wrong and nothing needs a fix. The follow-ups are the unpinned edges that a future refactor can still move: image 1.5, non-square downscale just over the cap, extreme aspect ratios, very large dimensions, several grapheme shapes, and the missing suite floor (Windows now runs the file but does not gate on it).
