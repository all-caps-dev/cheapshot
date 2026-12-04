# Review: PR #69 (CHE-148), mask fence lines

Reviewed commit: `b4a76878b387e907a2b5f65969ee41d166c17f84`, the squash merge of PR #69.
Advisory review only; no source or test files were changed. Line numbers are from that commit
unless marked "current tree", which means the tree at `e6b98f94`, two commits behind origin/main `566127e3`; the cited files are unchanged between the two.

## Summary

PR #69 adds `Layout.textParts`, which returns the text output's lines and the ``` fence lines it
adds, and rebuilds `Layout.text` from it (`Sources/CheapshotPortable/OCR/Layout.swift:321-339` at
b4a7687). `Masker.renderedBoxes` reads a rendered pass through `Layout.textParts` and maps a fence
hit to the boxed lines on both sides (`Sources/CheapshotCore/Mask/Masker.swift:193-227` at
b4a7687). `mask` passes the checked read's own lines as the text output
(`Masker.swift:594-601`), which is the same array the text path redacts
(`Sources/CheapshotCore/Pipeline/Pipeline.swift:229-235`), so on the first round the fences are the
text output's fences, not a reconstruction.

TLDR: the first round's fence lines match `Layout.text` by construction, and the fuzz against the
real text output finds no fence-edge leak.

The match is structural, not approximate. `Layout.text` is now
`textParts(lines).map(\.text).joined(separator: "\n")` (`Layout.swift:322-324`), so every fence
line `renderedBoxes` inserts is a line `Layout.text` would print for the same array. `flag` covers
a fence hit through its single-line, neighbour-pair and whole-page checks
(`Masker.swift:253-269` at b4a7687) and its fence-window check (`Masker.swift:271-287`). A fence
line has no pixels, so a fence-only hit paints both neighbours (`Masker.swift:218-224`), which
fails closed.

The independent fuzz uses the real `Layout.text` and the real `Redactor` as its oracle and checks
every unpainted real line against the redacted text output
(`Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:205-229` at b4a7687). It asserts 0 leaks over
654 redacting pages with the backstop on and off (`MaskFenceLayoutTests.swift:261-267`), and 0 in
the gated larger run of 5,000 and 8,000 pages per seed (`MaskFenceLayoutTests.swift:271-277`). The
"7,370 redacting pages" figure comes from the commit message, not from the test file.

## Correctness risks

1. Re-read rounds read fences from a confidence-0 render, not the masked copy's text output.
   `mask`'s re-read loop calls `findBoxes(... textOutput: [])`
   (`Sources/CheapshotCore/Mask/Masker.swift:611-618` at b4a7687). With no `textOutput`, the only
   rendered pass is the layout pass, which `OCRSource.vision` reads at confidence 0
   (`Masker.swift:119`). The text output drops lines under the floor before it renders and joins them: the read path
   calls `OCR.recognizeLayoutChecked` at the floor and then `Layout.text`
   (`Sources/CheapshotCore/Pipeline/Pipeline.swift:231-233`), so a faint line that changes a
   monospace run can put a fence at a different place, or remove it, in the re-read pass compared
   with the masked copy's own text output. A fence-edge hit that appears only in that text output
   can then be missed. The first round is exact because it also reads `checked.lines`
   (`Masker.swift:600-601`, `189`); the gap is the re-read round.

2. Fence-neighbour selection ignores the floor, so a re-read round can paint the faint line instead
   of the at-or-above-floor line. `renderedBoxes` paints the nearest boxed line before and after a
   fence with no confidence filter (`Sources/CheapshotCore/Mask/Masker.swift:218-224` at b4a7687).
   On the confidence-0 layout pass (`Masker.swift:119`) that neighbour can be under the floor,
   while the text output, which drops faint lines before sorting, puts the next at-or-above-floor
   line against that fence. On the first round the exact `textOutput` read paints the right line
   (`Masker.swift:189`), so this under-paints only on a re-read round. Risks 1 and 2 were both
   addressed after the merge (see Follow-ups).

3. The probe index is decoded from a synthetic rect, which is fragile. `renderedBoxes` stores each
   part's index in `CGRect(x: CGFloat(k), ...)` and reads it back with `Int(b.rect.minX)`
   (`Sources/CheapshotCore/Mask/Masker.swift:206-213` at b4a7687). `flag` carries the probe box
   through unchanged today, so the decode is correct for current pages, but any future clipping,
   rounding or re-boxing of the probe rect would drop a hit or map it to the wrong line, and the
   `parts.indices.contains(k)` guard (`Masker.swift:213`) would silently skip it rather than fail.
   This is latent, not a current leak.

## Test gaps

1. No test drives a fence hit through `mask`'s re-read rounds. The fence tests call `Masker.boxes`
   or `renderedBoxes` once, and `testMaskReadsTheTextOutputWithItsFenceLines` stubs `layout` and
   `plain` to return nothing (`Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:139-154` at
   b4a7687), so the first re-read round reads empty passes and the loop returns at round 1. The
   re-read path (`Sources/CheapshotCore/Mask/Masker.swift:611-618` at b4a7687) is never exercised
   with a fence hit, which is why risks 1 and 2 were not caught by the commit's own tests. PR #73
   added a test that pins the re-read round's reading (the layout pass alone, through
   `Masker.boxes`, not through `mask`) for risk 2 (current tree
   `Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:139-155`).

2. The fuzz oracle skips fence-only hits. `leaks` skips every part with `line == nil`
   (`Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:221-222` at b4a7687), so a hit wholly
   inside a fence line is not checked by the fuzz; only
   `testHitWhollyInAFenceLinePaintsTheLinesAroundIt` covers it (`MaskFenceLayoutTests.swift:101-111`).
   The fuzz cannot prove that a fence-only hit paints both neighbours across the generated pages,
   even though that is the fail-closed requirement. A fence line has no pixels, so this is a gap in
   checking the fail-closed policy, not a leak the oracle could miss.

3. The large fuzz is gated off by default, so CI only runs the smaller seed.
   `testLargeGeometryFuzzLeaksNothing` skips unless `CHEAPSHOT_LARGE_FUZZ=1`
   (`Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:271-277` at b4a7687). The commit's
   7,370-page claim comes only from that gated run (CI documents the skip at current tree
   `.github/workflows/ci.yml:82`); normal CI proves 654 redacting pages
   (`MaskFenceLayoutTests.swift:261-267`).

4. An empty fence pair from a faint-only run is untested. The confidence-0 layout pass can fence a
   run made only of lines under the floor, producing a "```\n```" pair that the text output (faint
   lines dropped) does not have (`Sources/CheapshotCore/Mask/Masker.swift:193-227` at b4a7687; the
   current tree documents this at `Masker.swift:221-226`). The tests do not construct it. It can
   only over-paint, which the "never paint less" rule allows, but no test pins that it does not
   also change which real lines are painted.

5. The fuzz uses the same array for both plain passes. `plain: [lines, lines]`
   (`Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:216` at b4a7687) makes the
   language-correction-on and -off passes identical, while the real `mask` reads both
   (`Sources/CheapshotCore/Mask/Masker.swift:145-147` at b4a7687). This is a general coverage gap,
   not specific to fences, since the plain passes are read without fences.

## Follow-ups

1. CHE-148 follow-up A (commit `0e0935b0`, PR #73) fixed risk 2: a fence hit now paints the
   nearest at-or-above-floor neighbour as well as the nearest line of any confidence (current tree
   `Sources/CheapshotCore/Mask/Masker.swift:252-289`), with a re-read test at
   `Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:139-155`.

2. CHE-150 and CHE-152 (commit `5ac96dcb`, PR #78) fixed risk 1 and risk 3: a re-read round reads
   the masked copy's floor page before it may end (current tree
   `Sources/CheapshotCore/Mask/Masker.swift:950-960`), and `flagged` returns indexes so no box is
   decoded from a rect (current tree `Masker.swift:262`, inside `renderedBoxes` at `241-292`).

3. The docs overclaim "exactly" for every round. `site/src/content/docs/use.md:168-169` at
   b4a7687 says mask "reads the page with those lines in, exactly as the text output prints it."
   That is exact for the first round's `textOutput` read (`Masker.swift:600-601`, `189`), not for
   the re-read rounds (`Masker.swift:612`). The current tree still carries the same sentence
   (`site/src/content/docs/use.md:289-290`), while a re-read round now reads the masked copy's
   floor page only when a pass holds a line under the floor and nothing fresh was found (current
   tree `Sources/CheapshotCore/Mask/Masker.swift:957-960`). Soften it to say the first-round
   text-output read is exact and a re-read round reads the floor page only in that case.

4. Add a fence-only-hit assertion to the fuzz oracle: when a fence part is redacted, assert that
   both neighbouring real lines are painted. That closes test gap 2.

5. Run the large fuzz in a scheduled CI job, or lower its page count so it runs by default, so the
   7,370-page claim is re-proved rather than taken from a one-off run. That closes test gap 3.

## Verdict

sound with follow-ups.

The first-round guarantee is sound: `Layout.text` is defined from `textParts`, `mask` passes the
same checked-read array the text path redacts, and the fuzz against the real text output finds no
fence-edge leak. The residual problems are confined to re-read rounds, where the confidence-0
layout pass is a heuristic for the masked copy's text output, and they were closed by PR #73 and
PR #78. The probe-rect decode is a latent fragility, also removed by PR #78. No change to the
merged commit's first-round behaviour is needed; the follow-ups above keep the re-read path honest
and the docs accurate.
