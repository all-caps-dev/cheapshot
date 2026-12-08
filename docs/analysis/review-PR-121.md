# Advisory review: PR #121, re-read line check in mask (CHE-209)

Reviewed commit: `584897362a6c9fce043536ba986123a30a695da4`, "mask: refuse a re-read that brings back under half the unpainted lines (CHE-209) (#121)", 2026-12-02.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit, the tests it added, the changelog entry and the tree at origin/main `2f0e9d3`, the base when this review was written. **Every line citation is pinned:** `Masker.swift` and `MaskRereadTests.swift` lines are at `2f0e9d3`, and lines marked "at `5848973`" are at that commit; check them with `git show <sha>:<path>`, not against the branch tree. The branch has since been rebased onto `81e0e645`, where those files have moved on: six later PRs touch `Masker.swift`, and CHE-353 (#194) changed the threshold to `back * 2 < lines.count + missed`, so each non-finite unpainted rect counts as one line that never comes back. This review does not cover those later changes. `git diff 5848973 2f0e9d3` is empty for `Sources/CheapshotCore/Mask/Masker.swift` and `Tests/CheapshotCoreTests/MaskRereadTests.swift`, so those line numbers hold at both commits. `Tests/CheapshotCoreTests/MaskDifferentialTests.swift` and `CHANGELOG.md` changed after #121 (#122 grew the differential tests), so their citations are at `5848973`. It is a static read: no build or test was run for it.

## Summary

The commit adds a re-read-only line-recall check to `mask`. `ReadSite` (`Masker.swift:728`) marks whether a confidence-0 read is the first read of the original (`.first`) or a re-read of the masked copy (`.reread`). `rereadProvesNothing` (`Masker.swift:823-833`) keeps the CHE-64 all-empty rule at both sites, then at `.reread` only takes the seen boxes that lie outside every painted rect (`Masker.swift:825`), collapses them to one box per line with `distinctLines` (`Masker.swift:749-760`), counts how many distinct lines the read brings back with `readsLine` (`Masker.swift:788-791`), and returns true when `back * 2 < lines.count` (`Masker.swift:832`). `confirmedPasses` takes the site and re-runs a read that proves nothing once per `mask` call, then refuses with the caller's refusal (`Masker.swift:849-863`). The first read and the banded phase 2 read pass `.first` (`Masker.swift:904, 940`); every round of `settle` passes `.reread` (`Masker.swift:968-969`).

The first focus question, can a re-read still be accepted with unpainted lines missing: yes, by design. The check is a degraded-read detector, not a per-line guarantee. With five distinct unpainted lines, three back gives `6 < 5`, false, so the read is trusted and two unpainted lines, and any secret on them, go unread (`Masker.swift:832`). With two distinct lines, one back is exactly half and is trusted (`Masker.swift:814-817`), on purpose, because real Vision drops one of two lines on the two-line Retina page (`CHANGELOG.md:16` at `5848973`). The changelog lists this as a known limit.

The second focus question, is the under-half threshold tested at its edges: yes, at small counts. `testUnderHalfOfTheDistinctLinesBackFiresAndHalfDoesNot` pins zero to four of four, the two-line exact half, and none of one (`MaskRereadTests.swift:379-394`). `testANeighboursSliverDoesNotBringALineBack` pins one of three and two of three (`MaskRereadTests.swift:435-448`). `testAReReadThatKeepsUnderHalfIsRefusedAndOverHalfIsTrusted` pins two of five refused and three of five trusted through `mask` itself (`MaskRereadTests.swift:559-577`). `testOnlyUnpaintedLinesAreCounted` pins that painted lines and degenerate rects leave the denominator (`MaskRereadTests.swift:398-403`), and duplicate seen boxes are pinned not to change the answer (`MaskRereadTests.swift:408-430`). The property test pins that the re-read rule fires wherever main's rule fires and that `.first` matches main's formula exactly (`MaskRereadTests.swift:506-531`): that is the never-hides-less guarantee, and it holds in the code because the all-empty check runs before the share at every site (`Masker.swift:827`).

## Correctness risks

1. **A re-read is accepted with unpainted lines missing whenever at least half come back (`Masker.swift:832, 814-817`).** On a five-line page, three back trusts the read and leaves two lines unread; on a two-line page, one back trusts it and leaves one unread. A secret on a dropped line stays readable if the re-reads keep missing it. The changelog names this limit (`CHANGELOG.md:16` at `5848973`). It is the price of the Retina measurement, not a defect, but the commit narrows the CHE-64 gap rather than closing it.

2. **The count is per line, so a read that covers part of a line brings the whole line back (`Masker.swift:764-769, 788-791`).** `readsLine` compares the overlap with the narrower box's width, so a read box over the first word of a seen line box (for example only the `PASSWORD:` of a `PASSWORD: value` line, which Vision usually returns as one line box) counts that line as back. `sameLine` also merges a narrower box that lies at least 80 percent of its width inside a wider one on the same row, so if `seen` holds both a whole-row box and separate label and value boxes, they collapse to one line, and a re-read of the label alone brings it back. Either way the value's half was never read, and the read can be trusted when the other rows came back. The behaviour is documented ("a word box inside the line ... pass", `Masker.swift:786-787`) and never hides less than main. The merge itself is tested: `testWordBoxesInSeenCountAsTheirLine` puts a line box and two word boxes inside it in `seen` and pins four distinct lines in three orders (`MaskRereadTests.swift:484-495`), and `distinctLines([a, word])` and `distinctLines([word, a])` are each pinned as one line (`MaskRereadTests.swift:424-426`). What no test pins is a re-read of only a word box inside a merged line, such as the label alone, bringing the whole line back: that test re-reads the line box `a` (`MaskRereadTests.swift:490`), and `testABoxFromTheNextColumnDoesNotBringALineBack` passes the union only as a read box (`MaskRereadTests.swift:477`), never in `seen` (`MaskRereadTests.swift:467`).

3. **The greedy drift chain can keep two boxes for one line (`Masker.swift:745-747, 756`).** A box that drifts across rounds can chain (A like B, B like C, A not like C) and keep A and C as two distinct lines. A read box near the middle usually reads both, so numerator and denominator rise together, but the comment does not say when the answer changes. Low risk, untested.

4. **A line drifted by half its height counts twice (`Masker.swift:780`).** `distinctLines` pins `a` and `a.offsetBy(dx: 0, dy: 8)` as two lines (`MaskRereadTests.swift:427`), and `sameRow` needs the shared height to be strictly more than half of each box, so an 8 px shift on a 16 px line is not one row. A read box at either copy's position brings back only that copy, so one physical line can score one of two. Only a read box near the midpoint brings both back. The direction is safe (it can only add refusals), but it is an asymmetry worth naming.

5. **On a banded image the banded set alone is held only to the all-empty rule (`Masker.swift:853-854`).** The share is computed over the combined pass sets, so a banded re-read that brings back one of five unpainted lines passes when main's set brings back enough. A degraded banded read is caught only when it is fully empty. The changelog names this limit (`CHANGELOG.md:16` at `5848973`), and no test exercises the share on a banded image.

6. **The refusal says "blank" when the read was partial (`Masker.swift:719`).** A person deciding whether to approve the original sees a message that does not match what happened. The changelog notes it. No redaction risk; a reporting issue.

## Test gaps

1. **No edge test for `sameLineOverlap` at 0.8 (`Masker.swift:735`).** The tests use a box nudged a pixel on each edge, about 0.93 IoU (`MaskRereadTests.swift:410`), and a box offset by 8 px, IoU about 0.33 (`MaskRereadTests.swift:427`). Nothing pins a box just under 0.8 as two lines and just over as one, so a change to the constant could move the boundary silently.

2. **No edge test for `readsLine`'s strict half-width test (`Masker.swift:790`).** The comparison is `width * 2 > min(...)`, so a box sharing exactly half the narrower width must not bring a line back. The tests use a 2 px share and a full share (`MaskRereadTests.swift:462-478`), nothing at exactly half.

3. **No edge test for `sameRow`'s strict half-height test (`Masker.swift:780`).** The tests use 2 px of 20 px and a 56 px box over 20 px rows (`MaskRereadTests.swift:435-455`). A box sharing exactly half the height must not count, and nothing pins it at the read site.

4. **No test of the drift chain (`Masker.swift:745-747`).** The documented A like B, B like C, A not like C case has no test, so a change to the greedy order or the overlap constant could change the count without a red test.

5. **No test of a re-read of only part of a merged line (risk 2).** The merge of word boxes into their line box in `seen` is pinned (`MaskRereadTests.swift:484-495`), but every re-read there includes the line box itself (`MaskRereadTests.swift:490`), and the next-column test's `seen` is `[label, field, a, b]` with no union (`MaskRereadTests.swift:467`). Nothing pins a re-read of the label alone, with label and value inside one line box in `seen`.

6. **No CHE-209 share test on a banded image.** The differential stub blanks, specks and keeps only unbanded pass sets; banded reads pass through uncounted (`MaskDifferentialTests.swift:235-236` at `5848973`). `Calls.speck` and `Calls.keep` therefore never touch a banded set (`MaskDifferentialTests.swift:210-213, 224-233` at `5848973`), and the `.first`-only second clause for the banded set (`Masker.swift:853-854`) is unexercised.

7. **No test that a spent re-run refuses a later under-half read at once.** `testABlankFirstReadSpendsTheOncePerCallReRun` (`MaskRereadTests.swift:323-326`) covers the all-empty path. The CHE-209 path, where the first read spends `rerunLeft` and a later round's under-half re-read is refused with no second re-run (`Masker.swift:858`), is not pinned.

8. **The property test does not probe the exact-half boundary.** `testTheReReadRuleIsStrictlyStricterThanMains` (`MaskRereadTests.swift:506-531`) asserts only that the re-read rule is a superset of main's, over random rects. It never builds a read that brings back exactly half, and its random boxes are not realistic line and word shapes.

## Follow-ups

1. **Decide whether half is the right residual (`Masker.swift:832`).** Measure real Vision's per-line recall on the banding pages before tightening it. The two-line Retina page drops one of two, so a require-every-line rule would refuse a good image. A middle option, refuse when two or more distinct unpainted lines are missing, would catch the five-line case without touching the two-line one.

2. **Widen the share check to the banded set alone, or record why not (`Masker.swift:853-854`).** A test could pin the current behaviour first, then the change.

3. **Add the boundary tests above:** just under and just over 0.8 IoU for `sameLineOverlap` (`Masker.swift:735`), exactly half the narrower width for `readsLine` (`Masker.swift:790`), exactly half the height for `sameRow` (`Masker.swift:780`), the drift chain, a re-read of the label alone with label and value inside one line box in `seen` (gap 5), and a spent re-run before an under-half re-read (gap 7).

4. **Fix the refusal wording for a partial read (`Masker.swift:719`).** Say "blank or missing most of the unpainted lines", or add a second message for the partial case.

5. **No source change is needed for the reviewed goal.** The follow-ups are tests, wording and a policy decision, not a defect in the threshold logic.

## Verdict

sound with follow-ups.

The rule never writes a copy main refused: the all-empty check runs first at every site (`Masker.swift:827`) and the property test pins it (`MaskRereadTests.swift:506-531`). The threshold is tested at one, two, three, four and five distinct lines, including the exact-half cases at two and four. A re-read can still be accepted with unpainted lines missing, by design at exactly half and above, and that residual is documented. The follow-ups are edge tests, the banded-set hole and the refusal wording.
