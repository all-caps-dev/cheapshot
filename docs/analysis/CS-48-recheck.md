# CS-48 re-check: blank neighbours on main after #66 and #69

Date: 2026-11-29 (UTC 2026-11-29T05:15Z).
Tree: first run on worktree `dsn2/CS-48` at `f8f2928` (release: date 0.6.5); re-run 2026-11-29T17:09Z on `dcb925c` (release: cheapshot-mcp 0.1.4 and plugin 0.1.4, #71), the main this branch is cut from. Neither `git diff ec87c12 f8f2928` (only `CHANGELOG.md`) nor `git diff f8f2928 dcb925c` (release notes, plugin and site docs) touches `Sources`, so `Sources/CheapshotCore/Mask/Masker.swift` is byte-identical to the `ec87c12` main the task names. #66 is `f6e9736` (blank-neighbour fix), #69 is `b4a7687` (fence lines in the text-output read).

## Verdict

Fixed, for every shape tested. No fail-open survived in the mask path on this tree: every test in `Tests/CheapshotCoreTests/MaskBlankNeighbourRecheckTests.swift` passes, and every line holding part of each synthetic secret gets a box. No `XCTSkipUnless` was needed and no `XCTExpectFailure` is used.

The mechanism that closes these shapes is the same in each case: `Masker.flag` reads the page with blank lines taken out (`nonBlank`), checks the pairs that only meet across a removed run (`gapPairs`), and attributes a changed page back to the lines it came from (`spanLines`), then paints the removed lines between two touched lines. The blank skip is not tied to the blank's confidence, so a confidence-0 blank at floor 0 is handled like any other blank.

## Tests and results

Each test was run with `swift test --filter 'MaskBlankNeighbourRecheckTests'`. All 11 pass.

| # | Test | Shape | Result |
|---|---|---|---|
| 1 | `testTwoEmptyBlanksBetweenHalvesArePainted` | `(A, "", "", B)` | pass |
| 2 | `testTwoFaintBlanksBetweenHalvesArePaintedWhereTheTextOutputDropsThem` | two blanks under the floor, so the text output drops them and redacts | pass |
| 3 | `testMixedBlankKindsBetweenHalvesArePainted` | empty, spaces, tab, NBSP, U+3000, CR | pass |
| 4 | `testBlankLineAtConfidenceZeroAtFloorZeroIsPainted` | blank at confidence 0, `minConfidence` 0 | pass |
| 5 | `testBlankLineAtConfidenceZeroAtFloorZeroWithARuleThatNamesItIsPainted` | same floor, rule names the blank (`A\n\nB`) | pass |
| 6 | `testHitSplitByABlankInsideAFencedRunIsPainted` | blank between halves inside a fenced monospace run | pass |
| 7 | `testFaintBlankInsideAFencedRunIsPaintedWhereTheTextOutputDropsIt` | fenced run, blank under the floor, plain two-line rule | pass |
| 8 | `testHitSplitByABlankAtAColumnBreakIsPainted` | two-pane layout, blank at the column break, rule names it | pass |
| 9 | `testFaintBlankAtAColumnBreakIsPaintedWhereTheTextOutputDropsIt` | two-pane layout, blank under the floor, plain rule | pass |
| 10 | `testThreeLineHitWithABlankBetweenEachLineIsPainted` | `A, "", B, "  ", C` | pass |
| 11 | `testThreeLineHitWithFaintBlanksBetweenEachLineIsPainted` | same, blanks under the floor | pass |

Red run: the first run had one test fail on two assertions, both from an off-by-one in the test's own expected index set (six blanks put the second half at index 8, not 7). The test was corrected. No source line was touched, and no failure came from `flag`.

## Exact line pairs that fire

For each shape, the reading and the pair (or attribution) that paints it. Indexes are into the line array the test passes, in reading order.

1. Two empty blanks: `nonBlank` is `[0, 1, 4, 5]`; `gapPairs` checks `(1, 4)`, `redact("creds-begin\n" + hex)` differs from the two halves' own redactions, so it paints `1...4`. The blank-free page also redacts, and `spanLines` marks the two halves, whose adjacent-touched rule paints `1...4` again.
2. Two faint blanks: `shown` and `nonBlank` are both `[0, 1, 4, 5]`; the same `(1, 4)` pair fires. The text output at 0.5 drops the blanks and its page reads `creds-begin\n<hex>`, which the rule redacts.
3. Mixed kinds: all six blanks satisfy `Masker.isBlank` (`Character.isWhitespace`), so `nonBlank` is `[0, 1, 8, 9]`; the pair `(1, 8)` fires and paints `1...8`.
4. Floor 0, blank confidence 0, plain rule: at floor 0 the blank is at the floor, so `shown` is every line; `nonBlank` is `[0, 1, 3, 4]` and the pair `(1, 3)` fires, painting `1...3`.
5. Floor 0, rule names the blank: the real page (all lines, blank included) redacts; `spanLines` marks the three lines of the match and the adjacent-touched rule paints `1...3`.
6. Fenced run, rule consumes the blank: `renderedBoxes` builds the probe `["```", "creds-begin", "", hex, "tail99", "```"]`; the rendered page redacts and `spanLines` marks probe indexes `1, 2, 3`, which map to lines `0, 1, 2`. The `nonBlank` probe reading also pairs `(1, 3)` and paints the same range.
7. Fenced run, faint blank, plain rule: the text output drops the blank and its page reads `creds-begin\n<hex>`; the plain pass `nonBlank` pairs the two halves and the probe's `nonBlank` reading pairs `(1, 3)`, so the halves and the blank are painted.
8. Column break, rule names the blank: the all-lines page redacts; `spanLines` marks `1, 2, 3`. Note that the `gapPairs` check does not fire here, because the rule needs the blank (`creds-begin\n<hex>` does not match); this shape is closed by the attribution path, not the pair path.
9. Column break, faint blank, plain rule: the text output drops the blank, then sorts the left column's three remaining lines before the right column's, so its page reads `left one\nleft two\ncreds-begin\n<hex>\n...` and the rule redacts. The mask's filtered re-sort (`readSorted` of the lines at or above the floor) produces the same adjacency, and the at-0 `nonBlank` reading pairs `(2, 4)` and paints `2...4`.
10. Three-line hit with blanks: `nonBlank` is `[0, 1, 3, 5, 6]`; the blank-free page redacts, `spanLines` marks the three hit lines, and the adjacent-touched rule paints `1...3` and `3...5`.
11. Three-line hit with faint blanks: the same path, with the blanks removed by `shown` as well as `nonBlank`; the halves get redacted boxes, not only the blanks' own low-confidence boxes.

## Why the old fail-open does not come back in these shapes

The old failure was that line `i` was only ever paired with line `i + 1`. #66 added readings with blank lines removed (`nonBlank`, and `shownNonBlank` for a blank next to a faint line), and `gapPairs` checks a pair across any run the reading removed, painting the whole run between the halves. `spanLines` then attributes a changed blank-free page back to the lines it came from, and the adjacent-touched rule fills in the removed lines. Neither path looks at the blank's confidence, so the floor-0 case is the same code path as the floor-0.5 case.

## Residual shapes considered

- A line Swift does not classify as whitespace (U+200B zero-width space, U+FEFF) is not skipped. If it sits between the halves, the mask does not join them across it; but the text output keeps that line at or above the floor too, so it does not redact across it either. If the line is under the floor, the text output drops it and the mask's `shown` reading drops it, so the halves are joined. Either way the mask cannot hide less than the text output.
- A blank next to a fence where the halves are split by the fence itself (first half prose, second half inside a run) is covered by the plain passes, which read the page without fence lines. `findBoxes` always runs both plain passes, so that reading exists in production.
- The geometry fuzz in `MaskFenceLayoutTests` already covers random fences, blanks, faint lines and two-pane pages. This file pins the named CS-48 shapes so a future change to the blank skip or the fence probe fails a named test, not only a fuzz seed.

## Verify

```
swift test --filter 'MaskBlankNeighbourRecheckTests|MaskSpanTests' && test -s docs/analysis/CS-48-recheck.md
```

Result: `MaskBlankNeighbourRecheckTests` 11 tests, 0 failures; `MaskSpanTests` all pass. The existing `MaskFenceLayoutTests` was also run and stayed green. No file under `Sources` was changed.
