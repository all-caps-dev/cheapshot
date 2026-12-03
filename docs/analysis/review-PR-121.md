# Review of PR #121: a re-read that brings back under half the unpainted lines (CHE-209)

Advisory review of squash commit `584897362a6c9fce043536ba986123a30a695da4`, merged. Nothing in
this document ships code; no source or test file was changed. Read with `git log -p -1 5848973`,
the current tree at `3e67687`, the tests the commit added, and the changelog entry.

**Scope.** The new `ReadSite` split, `distinctLines`, `sameLine`, `sameRow`, `readsLine`,
`overlapShare`, the changed `rereadProvesNothing`, `confirmedPasses`, and the `settle` call site.
The files are byte-identical between `5848973` and the current tree (`git diff --stat` is empty
for them), so every citation below is valid at both.

**TLDR:** Yes, a re-read can still be accepted with unpainted lines missing. The rule refuses only
when fewer than half the distinct unpainted lines come back (Masker.swift:832), so exactly half or
more is trusted and a dropped secret line passes whenever the other half came back. That is the
documented residual, not a bug. The change is strictly stricter than main (Masker.swift:852-855),
the under-half threshold is tested at counts one through five including the exact-half cases, and
the gaps are edge tests and a banded-image hole, so the verdict is sound with follow-ups.

## Summary

The commit adds a re-read-only line-recall check to `mask`. `ReadSite` (Masker.swift:728) marks
whether a confidence-0 read is the first read of the original (`.first`) or a re-read of the masked
copy (`.reread`). `rereadProvesNothing` (Masker.swift:823-833) keeps the CHE-64 all-empty rule at
both sites, then at `.reread` only counts the seen boxes that lie outside every painted rect
(Masker.swift:825), collapses them to one box per line with `distinctLines` (Masker.swift:749-760),
counts how many distinct lines the read brings back with `readsLine` (Masker.swift:788-791), and
returns true when `back * 2 < lines.count` (Masker.swift:832). `confirmedPasses` takes the site and
re-runs a read that proves nothing once per `mask` call, then refuses with `blankRereadRefusal`
(Masker.swift:849-863). The first read and the banded phase 2 read pass `.first` (Masker.swift:904,
940); every round of `settle` passes `.reread` (Masker.swift:968-969).

The focus question, can a re-read still be accepted with unpainted lines missing: yes. The check is
a degraded-read detector, not a per-line guarantee. With five distinct unpainted lines, three back
scores `6 < 5` false and is trusted, so two unpainted lines, and any secret on them, go unread
(Masker.swift:832). With two distinct lines, one back is exactly half and is trusted (Masker.swift:
814-817), which the commit does on purpose because real Vision drops one of two on the two-line
Retina page (CHANGELOG.md:16). A read that brings back at least half and drops the rest still
passes.

The under-half threshold is tested at its small-count edges. `testUnderHalfOfTheDistinctLinesBack
FiresAndHalfDoesNot` pins zero to four of four, and the two-line exact half (MaskRereadTests.swift:
379-394). `testANeighboursSliverDoesNotBringALineBack` pins one of three and two of three
(MaskRereadTests.swift:435-448). `testAReReadThatKeepsUnderHalfIsRefusedAndOverHalfIsTrusted` pins
two of five refused and three of five trusted through `mask` (MaskRereadTests.swift:559-577). One
line missed fires (MaskRereadTests.swift:393). `testOnlyUnpaintedLinesAreCounted` pins that painted
lines and degenerate rects leave the denominator (MaskRereadTests.swift:398-403). Duplicate seen
boxes are pinned not to change the answer (MaskRereadTests.swift:408-430). The property test pins
that the re-read rule fires wherever main's rule fires and that `.first` matches main's formula
exactly (MaskRereadTests.swift:506-531), which is the never-hides-less guarantee (Masker.swift:
852-855).

## Correctness risks

1. **A re-read is accepted with unpainted lines missing whenever at least half come back
   (Masker.swift:832, 814-817).** This is the answer to the focus question. On a five-line page,
   three back trusts the read and leaves two lines unread; on a two-line page, one back trusts it
   and leaves one unread. A secret on a dropped line stays readable if the re-reads keep missing
   it. The changelog names this as a known limit (CHANGELOG.md:16). It is the price of the Retina
   measurement, not a defect, but it means the commit does not close CHE-209 completely.

2. **A wide seen box merges a label and its secret field into one line, and a re-read of only the
   label brings the row back (Masker.swift:764-769, 749-760, 788-791).** `sameLine` merges any
   narrower box that lies at least 80 percent of its width inside a wider box on the same row, and
   `readsLine` then counts the merged line as back from a box over the label half. Concrete case:
   Vision once returned one box over `PASSWORD` plus the value on one row. `distinctLines` collapses
   them to one line. A re-read that returns only `PASSWORD` scores that line back, so the value
   half was never read and the read can still be trusted when the other rows came back. The tests
   cover adjacent label and field boxes (`testABoxFromTheNextColumnDoesNotBringALineBack`,
   MaskRereadTests.swift:462-478), but they pass the union only as a read box (MaskRereadTests.swift:
   477), never as a box in `seen`, so the merge path is untested.

3. **The greedy drift chain can keep two boxes for one line (Masker.swift:745-747, 756).** A box
   that drifts across rounds can chain (A like B, B like C, A not like C) and keep A and C as two
   distinct lines. A read box usually matches both, so the numerator and denominator both rise and
   the tested shapes keep the same answer, but the code comment does not pin when the answer
   changes. Low risk, untested.

4. **A vertical drift of half a line height is counted as a different line but can never bring a
   line back (Masker.swift:780).** `distinctLines` pins `a` and `a.offsetBy(dx: 0, dy: 8)` as two
   lines (MaskRereadTests.swift:427), while `sameRow` requires the shared height to be strictly more
   than half of each box, so an 8 px shift on a 16 px line is not one row. A line Vision drifts by
   half its height is counted twice in the denominator and can be brought back by neither copy. The
   direction is safe (it refuses more) but it is an asymmetry worth naming.

5. **On a banded image the banded set alone is held only to the all-empty rule (Masker.swift:
   853-854).** The share is computed over the combined pass sets, so a banded re-read that brings
   back one of five unpainted lines passes if main's set brings back enough. A degraded banded read
   is caught only when it is fully empty. The changelog names this as a known limit
   (CHANGELOG.md:16), and no test exercises the share on a banded image.

6. **The refusal says "blank" even when the read was partial, not blank (Masker.swift:719).** A
   person deciding whether to allow the original sees a message that does not match what happened.
   The changelog notes it (CHANGELOG.md:16). No redaction risk, but it is a correctness-of-reporting
   issue.

## Test gaps

1. **No edge test for `sameLineOverlap` at 0.8 (Masker.swift:735).** The tests use a box nudged a
   pixel on each edge, about 0.93 IoU (MaskRereadTests.swift:410), and a box offset by 8 px, 0.5 IoU
   (MaskRereadTests.swift:427). Nothing pins 0.79 as two lines and 0.81 as one, so a change to the
   constant could move the boundary silently.

2. **No edge test for `readsLine`'s strict half-width test (Masker.swift:790).** The comparison is
   `width * 2 > min(...)`, so a box sharing exactly half the narrower width must not bring a line
   back. The tests use a 2 px share and a full share (MaskRereadTests.swift:462-478), nothing at
   exactly 50 percent.

3. **No edge test for `sameRow`'s strict half-height test (Masker.swift:780).** The tests use 2 px of
   20 px (10 percent) and a 56 px box over 20 px rows (MaskRereadTests.swift:435-455). A box sharing
   exactly half the height must not count, and nothing pins it.

4. **No test of the drift chain (Masker.swift:745-747).** The documented A like B, B like C, A not
   like C case has no test, so a future change to the greedy order or the overlap constant could
   change the count without a red test.

5. **No test of a wide box in `seen` merging a label and its secret field (risk 2).**
   `testABoxFromTheNextColumnDoesNotBringALineBack` uses the union as a read box only
   (MaskRereadTests.swift:477); the `seen` set there is `[label, field, a, b]` with no union
   (MaskRereadTests.swift:467).

6. **No CHE-209 share test on a banded image.** The differential stub blanks, specks and keeps only
   unbanded pass sets; banded reads pass through uncounted (MaskDifferentialTests.swift:235-236).
   `Calls.speck` and `Calls.keep` therefore never touch a banded set (MaskDifferentialTests.swift:
   211-213, 224-233), and the `.first`-only second clause for the banded set (Masker.swift:853-854)
   is unexercised.

7. **No test that a spent re-run refuses a later under-half read without a second re-run.**
   `testABlankFirstReadSpendsTheOncePerCallReRun` (MaskRereadTests.swift:323) covers the all-empty
   path. The CHE-209 path where the first read spends `rerunLeft` and a later round's under-half
   re-read is refused immediately is not pinned.

8. **The property test does not check the exact-half boundary.** `testTheReReadRuleIsStrictly
   StricterThanMains` (MaskRereadTests.swift:506-531) asserts only that the re-read rule is a
   superset of main's, over random rects. It never builds a read that brings back exactly half, and
   its random boxes are not realistic line and word shapes.

## Follow-ups

1. **Decide whether the half threshold is the right residual (Masker.swift:832).** Measure real
   Vision's per-line recall on the banding pages before tightening it. The two-line Retina page
   drops one of two (CHANGELOG.md:16), so a require-every-line rule would refuse a good image. A
   middle option, refuse when two or more distinct unpainted lines are missing, would catch the
   five-line case without touching the two-line one.

2. **Widen the share check to the banded set alone, or record the reason not to (Masker.swift:
   853-854).** The current code trusts a banded set that brings back one of five when main's set is
   full. A follow-up test could pin the current behaviour first, then the change.

3. **Add the boundary tests above:** 0.79 and 0.81 IoU for `sameLineOverlap` (Masker.swift:735),
   exactly half the narrower width for `readsLine` (Masker.swift:790), exactly half the height for
   `sameRow` (Masker.swift:780), the drift chain, and a union box in `seen` (risk 2).

4. **Fix the refusal wording for a partial read (Masker.swift:719).** Either say "blank or missing
   most of the unpainted lines", or add a second message for the partial case, so the person
   deciding to allow sees what happened.

5. **Document or cap the greedy chain (Masker.swift:745-747).** A comment is there; a test or a
   note on when the count changes would keep it honest.

6. **No source change is needed for the reviewed goal.** The follow-ups are tests and wording, not a
   defect in the threshold logic.

## Verdict

sound with follow-ups

The rule is strictly stricter than main (Masker.swift:852-855, MaskRereadTests.swift:506-531), so it
never writes a copy main refused. The threshold is tested at one, two, three, four and five distinct
lines, including the exact-half cases at two and four, and the never-hides-less property is pinned.
The focus question is answered: yes, a re-read can still be accepted with unpainted lines missing,
by design at exactly half and above (Masker.swift:832, 814-817), and that residual is documented.
The follow-ups are edge tests, a banded-image hole and the refusal wording, not a fix to the
threshold.
