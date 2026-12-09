# Review: PR #241 (82cee516): image token estimate follows the 28 px patch rule and resolution tiers

Advisory review of merged PR #241, squash commit 82cee516 on main. Read only; no source file was
changed. Every line number below is anchored at this branch's base, origin/main 2fa5326. No
commit between the merge and that tip touched `Sources/CheapshotPortable/Tokens.swift`,
`Sources/CheapshotCLI/Runner.swift`, `Sources/CheapshotCLI/Output.swift` or the two
portable token test files (confirmed with `git log 82cee516..2fa5326 --` over those paths), so those
numbers match 82cee516 directly. `README.md` and `CHANGELOG.md` did change after the merge
(69b22d4, #256; 01c11e1, #258), but the two lines cited here, `README.md:30` and `CHANGELOG.md:9`,
still read as they did. The review weighs the rewritten estimator, the tier wiring, the
help and changelog text and the five updated test files as shipped.

## Summary

The commit replaces the old `(w * h) / 750` after a 1568 px long-edge cap with a port of
Anthropic's reference resize: an image costs `ceil(w / 28) * ceil(h / 28)` visual tokens after it
is shrunk to the largest aspect-preserving size that fits both a long-edge limit and a token
budget (`Tokens.swift:48-52` for the entry point, `Tokens.swift:55-57` for the patch count,
`Tokens.swift:61-85` for the resize). Two tiers are encoded: high (Claude 4.7 and later, 2576 px,
4784 tokens) and standard (older models, 1568 px, 1568 tokens), as `Tier.maxEdge` and
`Tier.maxTokens` (`Tokens.swift:23-24`). The default tier is high (`Tokens.swift:26-29`, read once
at `Tokens.swift:40`); `CHEAPSHOT_IMAGE_TIER=standard` selects the other, and a non-empty value
that names no tier falls back to high and is reported once on stderr (`Tokens.swift:33-36`,
`Runner.swift:34-39`). `README.md:30`, the `--stats` help text (`Output.swift:53-54`) and one
CHANGELOG entry (`CHANGELOG.md:9`) carry the new figures.

The numbers in the new comments match the tests and the README. Each was recomputed against a
standalone port of the reference resize: 200x200 standard is 64 and 1000x1000 is 1296
(`TokensTests.swift:8-9`), 1568x1568 is capped by tokens to 1092x1092 = 1521 standard and is
unresized 3136 high (`TokensTests.swift:14-19`, `TokensTests.swift:58-60`), a 2880x1800 capture is
1389x868 = 1550 standard and 2420x1512 = 4698 high (`TokensTests.swift:21-26`,
`TokensTests.swift:58-62`), and a 1224x1584 PDF page is 44x57 = 2508 high
(`TokensTests.swift:79-86`, `RunnerTests.swift:603`). The README's two ceilings, "up to 4,784
tokens on Claude 4.7 and later, up to 1,568 on older models" (`README.md:30`), equal
`Tier.high.maxTokens` and `Tier.standard.maxTokens` (`Tokens.swift:24`). The change meets its goal;
the risks below concern the two environment reads behind the tier and the ledger seam across the
rule change; two checks on the resize (the integer edge test and the rounding mode) follow them.

## What changed

1. `Sources/CheapshotPortable/Tokens.swift`, +84 lines. A header comment states the rule and the
   two tiers (`Tokens.swift:4-11`). `patch = 28` (`Tokens.swift:14`). A nested `Tier` enum adds
   `maxEdge`/`maxTokens` (`Tokens.swift:17-24`), an environment reader that defaults to high
   (`Tokens.swift:26-29`) and an `unrecognised(in:)` helper that returns the bad value only for a
   non-empty, non-tier string (`Tokens.swift:31-36`). A process-level `tier` is read once from
   `ProcessInfo` (`Tokens.swift:39-40`). The public two-argument `image` delegates to it
   (`Tokens.swift:42-45`); the three-argument form guards non-positive sizes and runs resize then
   patch count (`Tokens.swift:47-52`). `resizedSize` is the port: a `fits` predicate compares the
   padded edges to `maxEdge / patch` and the patch product to `maxTokens` (`Tokens.swift:64-69`),
   an early return keeps in-limit sizes unchanged (`Tokens.swift:70`), portrait cases recurse
   through a flip (`Tokens.swift:71-74`), and the landscape case binary-searches the long edge
   (`Tokens.swift:75-84`) with `short(_:)` rounding half to even (`Tokens.swift:78`). The ceil
   division in `fits` (`Tokens.swift:67`) is written as `(n - 1) / patch + 1` to avoid overflow at
   `Int.max`.
2. `Sources/CheapshotCLI/Runner.swift`: the tier warning (`Runner.swift:34-39`) is placed after
   `makeRedactor` (`Runner.swift:31-32`) and before the command switch (`Runner.swift:41`), so a
   rules load error stays the first `cheapshot: ` line on exit 2; the comment states that the Read
   hook and the MCP server build their message from that line (`Runner.swift:35-36`).
3. `Sources/CheapshotCLI/Output.swift`: the `--stats` line now names the Claude 4.7+ default and
   `CHEAPSHOT_IMAGE_TIER=standard` (`Output.swift:53-54`).
4. `README.md`: the "Why" paragraph rewritten to the `ceil(... / 28)` rule, the two ceilings and
   the prompt-cache note (`README.md:30`).
5. `CHANGELOG.md`: one `### Changed` entry under 0.7.1 (unreleased) with the rule, both tiers, the
   three corrected before/after figures (1568x1568: 3278 to 3136 high, 1521 standard; 2880x1800:
   2049 to 4698 high, 1550 standard; 1224x1584: 2533 to 2508) and a note that already-written
   ledger lines keep their old numbers (`CHANGELOG.md:9`).
6. Tests: `TokensTests.swift` gains nine patch-rule, tier and overflow tests
   (`TokensTests.swift:7-92`); `TokensEdgeTests.swift` is renumbered to the new ceilings and adds a
   token-limit cap loop (`TokensEdgeTests.swift:8-37`); `RunnerTests.swift` adds
   `testUnrecognisedImageTierWarns` (`RunnerTests.swift:405-431`) and moves the blank-image, PDF and
   video token figures to 32, 2508 and 132/198 (`RunnerTests.swift:449`, `RunnerTests.swift:603`,
   `RunnerTests.swift:871`); `VideoDedupeTests.swift` and `VideoTranscriberTests.swift` move the
   per-frame counts from the `/750` values to 2 and 66 per frame.

No `Package.swift`, `Exports.swift` or `project.pbxproj` change.

## Risks

1. Two different dictionaries drive the one tier. The count uses the static `Tokens.tier`, read
   from `ProcessInfo.processInfo.environment` at `Tokens.swift:40`; the stderr warning uses
   `io.environment` at `Runner.swift:37`. In the shipped binary these are the same map, because the
   real `CLIIO` is built with `environment: ProcessInfo.processInfo.environment`
   (`CLIIO.swift:92`), so the two agree. They diverge inside a test process, where `run(...)`
   injects `io.environment` (`RunnerTests.swift:29-36`) but `Tokens.tier` is fixed at the first
   `ProcessInfo` access. The tests already work around this: `testTwoArgumentImageUsesProcessTier`
   recomputes `expected` from `ProcessInfo` rather than the injected dict
   (`TokensTests.swift:82-85`), and `testUnrecognisedImageTierWarns` asserts only the warning
   string, not the token value (`RunnerTests.swift:416`). Worth one line so a later edit does not
   assume `io.environment` is what `Tokens.image(width:height:)` sees.
2. The ledger is a seam between two rules. `saved` is derived from the image estimate
   (`Ledger.swift:55`, `max(0, imageTokens - textTokens)`), and `CHANGELOG.md:9` states that already-written ledger lines
   keep their old `/750` numbers. A `ledger` summary that spans the upgrade therefore adds figures
   from two different estimators (the summary's `imageTokens`, `saved` and `percent`,
   `Ledger.swift:81`). This is the
   intended behavior for an immutable log, not a defect, but the saved percentage for a window that
   crosses 0.7.1 is not comparable to a single-rule window.
3. Checked, not a risk: the integer edge test in `fits` is exact for any `maxEdge`. The test is
   `pw <= maxEdge / patch` with integer division (`Tokens.swift:68`), and `pw` is itself an integer
   patch count (`Tokens.swift:67`), so `pw <= floor(maxEdge / 28)` holds exactly when
   `pw * 28 <= maxEdge`. Truncation can never accept a padded edge over the limit. For both shipped
   tiers the division has no remainder anyway (2576 / 28 = 92, 1568 / 28 = 56).
4. Checked, not a risk: the long-edge binary search is monotonic. With the landscape branch the
   aspect ratio is >= 1 (`Tokens.swift:77`), so `short(_:)` (`Tokens.swift:78`) and the padded patch
   counts are non-decreasing in the long edge, which makes `fits` true then false and validates the
   search bounds `lo = 1`, `hi = min(width, maxEdge + 1)` (`Tokens.swift:79-83`). The boundary
   values are pinned directly (`TokensEdgeTests.swift:26-32`).
5. Overstated as proven: the rounding mode. `short(_:)` uses `.toNearestOrEven`
   (`Tokens.swift:78`), which the code comment says matches Python's `round()` and the live API
   (`Tokens.swift:76`). But no test pins it. The A4 scan and 4K cases (`TokensTests.swift:33-34`,
   `TokensTests.swift:54-55`) land on 924x1307 and 2576x1449 under half-up rounding too. The only
   tested shapes where the mode changes the result are 2880x1800 high (2420x1512 half-even,
   2419x1512 half-up) and 2000x1500 standard (1270x952 against 1269x952), and both are asserted
   only as token counts (`TokensTests.swift:62`, `TokensTests.swift:30`), which come out the same
   (4698 and 1564) either way. A switch to `.toNearestOrAwayFromZero` would pass the suite.

## Test coverage

The estimate is well covered. The build report says `swift build` completed and
`swift test --filter 'TokensTests|TokensEdgeTests'` ran 15 tests with 0 failures (TokensTests has 11
test methods, TokensEdgeTests 4); the review pass did not rerun them. Coverage is direct on every
new branch except the rounding mode (risk 5):

- Patch count and partial patches: `TokensTests.swift:7-12` and `TokensEdgeTests.swift:16-20` pin
  64, 1296, 1521, and that 1x1, 28x28, 29x28 cost 1, 1, 2.
- Token cap versus edge cap: `TokensTests.swift:14-19` shows 1568x1568 is bounded by tokens, and
  the `for` loop at `TokensEdgeTests.swift:33-36` shows no standard-tier size exceeds 1568.
- Both tiers and the docs table: `TokensTests.swift:28-69` covers 1920x1080, 2000x1500, 3840x2160,
  the phone and strip shapes, high and standard.
- Tier selection and the warning: `TokensTests.swift:71-77` for `Tier.from`, and
  `RunnerTests.swift:405-431` for the end-to-end stderr warning, the silent valid case and the
  ordering against a broken rules file (`RunnerTests.swift:422-430`).
- Overflow guard: `TokensTests.swift:88-92` runs `Int.max` shapes without trapping.
- Downstream counts: the blank-image JSON (`RunnerTests.swift:449`), the two-page PDF
  (`RunnerTests.swift:603-604`), the video stats line (`RunnerTests.swift:871-875`) and the per-frame
  values in `VideoDedupeTests.swift` and `VideoTranscriberTests.swift` all move to the patch figures.
  Only the PDF case is asserted against `Tokens.image` (`RunnerTests.swift:604`); the others assert
  literal figures (32 at `RunnerTests.swift:449`, 132 and 198 at `RunnerTests.swift:871` and
  `:879`, and 2 or 66 tokens per frame in the video tests).

The gap is the same seam risk 1 names: no test exercises the two-argument `Tokens.image` against an
`io.environment` that differs from `ProcessInfo`, because in-process the static tier is fixed at
first read. `testTwoArgumentImageUsesProcessTier` (`TokensTests.swift:79-86`) is the closest pin and
it reads the count and the expectation from the one source, so it cannot catch a future split where
the warning path and the count path read different maps.

## Follow-ups

1. Fold the stale docs onto the patch rule. `docs/analysis/notes-token-estimate.md:11` and `:43-49`
   still teach `(w * h) / 750`, the 1568 px-only cap and "1x1 rounds to 0", and
   `site/src/content/docs/introduction.mdx:31` still says "roughly `(width x height) / 750`".
   CHE-721 tracks the site intro; the analysis note is a second stale doc to add to it. Not fixed
   here, per the task.
2. Close the split in risk 1. In-process, `Tokens.tier` is a `static let` fixed on first access, and in
   a CLI subprocess `io.environment` is `ProcessInfo`'s map (`CLIIO.swift:92`), so neither kind of test
   can set the two apart. Either thread the tier from `io.environment` into the count, or add a
   subprocess test that runs with `CHEAPSHOT_IMAGE_TIER=standard` and asserts the count and the
   warning both follow it.
3. Consider stating the 0.7.1 rule boundary in the `ledger` summary header (the summary fields at
   `Ledger.swift:81`) so a window that straddles the change is read as a mix of two
   estimators (risk 2).
4. Pin the rounding mode (risk 5): assert the resized size, not only the token count, for a shape
   where half-even and half-up differ, such as `resizedSize` of 2880x1800 on the high tier
   (2420x1512) next to the token assertion at `TokensTests.swift:62`.
