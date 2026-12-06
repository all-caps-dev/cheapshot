# Test gaps: Tokens, Layout and ReadCoverage (CHE-567)

Read-only report. No source or test file was changed and `swift test` was not run. Branches in
`Sources/CheapshotPortable/Tokens.swift`, `Sources/CheapshotPortable/OCR/Layout.swift` and
`Sources/CheapshotPortable/OCR/ReadCoverage.swift` were matched against
`Tests/CheapshotPortableTests` with Grep. Where a grep found no match, the pattern is named.
Scope: built on main 6f0ac742 and checked by the review against the current tree origin/main
6f0ac742 (no reviewed commit; the branch adds only this doc).

## Summary

- Tokens.swift is fully reached: every guard, the downscale arm and the text floor have a test.
- Layout.swift: every branch that shapes fenced text, indents, column order and the reading order
  is reached except eight. Five are behavioural gaps a test could close (an out-of-range run, a
  run with no evidence at all, a measured cell width of zero or less, the explicit-run fallback
  to `cellWidth` when no line votes, and a zero cell that makes the indent count NaN), one is
  executed only by the oracle fuzz against a copy of the same code (the same-row same-left
  tie-break), and three are defensive arms no input can reach.
- ReadCoverage.swift: the coverage rule itself is well covered, including the exact-union,
  half-area, minShare and minProbe boundaries. Three gaps remain: `usableCount` has no test at
  all, the `maxX`/`maxY` overflow arm of `usable` is short-circuited by the area check in every
  existing fixture, and a zero-area intersection (boxes that only touch) is never exercised.
- Direction of risk: none of these gaps can make redaction paint less. Masking reads
  `Layout.textParts`, which paints every rendered line whatever its fence flag, and the
  ReadCoverage gaps can only make a read look thin, which asks for a re-read rather than dropping
  a line.

## Covered

Each line names the branch, its source file:line, and the test that reaches it.

- Tokens.image non-positive guard, Tokens.swift:6: TokensEdgeTests.swift:11-16.
- Tokens.image long-edge downscale, Tokens.swift:9: TokensTests.swift:8, TokensEdgeTests.swift:31-36
  (the 1568 boundary and both orientations).
- Tokens.text floor of 1, Tokens.swift:14: TokensEdgeTests.swift:41-69.
- Layout.cellWidth short-text guard, Layout.swift:91: LayoutTests.swift:12.
- Layout.cellWidth measured field wins when positive, Layout.swift:92: LayoutTests.swift:402.
- Layout.cellWidth box-width fallback, Layout.swift:93-94: LayoutTests.swift:404, 13.
- Layout.vote word-variation veto, Layout.swift:101: LayoutTests.swift:389-397.
- Layout.rowPitch empty input and zero-height filtering, Layout.swift:107-110: LayoutPitchTests.swift:26-40.
- Layout.edges and storedEdges, Layout.swift:131-146: LayoutMainOracleTests.swift:173-184,
  LayoutTests.swift:641-649.
- Layout.columns empty guard, Layout.swift:165: LayoutTests.swift:90.
- Layout.columns unplaced non-finite span, Layout.swift:174-175: LayoutTests.swift:554-566.
- Layout.columns span merge and new group, Layout.swift:180-186: LayoutTests.swift:462-479.
- Layout.columns single-column fallback, Layout.swift:188-189: LayoutTests.swift:496-509.
- Layout.columns nearest-column merge, Layout.swift:192-203: LayoutTests.swift:534-545, and the
  equidistant tie at LayoutTests.swift:590-599.
- Layout.columns unplaced lines appended to the last bucket, Layout.swift:203: LayoutTests.swift:560-565.
- Layout.readingOrder non-finite row parking, Layout.swift:229-231: LayoutTests.swift:247-252.
- Layout.readingOrder finite-row clamp, Layout.swift:233: LayoutTests.swift:259-267, 289-297.
- Layout.readingOrder non-finite left edge, Layout.swift:235: LayoutTests.swift:574-585.
- Layout.median odd and even counts, Layout.swift:248-250: LayoutPitchTests.swift:73-81.
- Layout.isTight including the non-positive median guard, Layout.swift:257-261:
  LayoutPitchTests.swift:45-68.
- Layout.monospaceRuns below minimumVotingLines, Layout.swift:298: LayoutTests.swift:68-71.
- Layout.monospaceRuns interior overrun split, Layout.swift:311-315: LayoutTests.swift:603-615.
- Layout.monospaceRuns trailing line inside and outside the span, Layout.swift:317:
  LayoutTests.swift:213-224 and 200-211.
- Layout.monospaceRuns voter collection and tightness break, Layout.swift:321-334:
  LayoutTests.swift:58-66, 389-397, 447-459.
- Layout.render explicit runs taken verbatim, cell and left edge from the voters, Layout.swift:347-354:
  LayoutTests.swift:364-378. That test does not reach the no-voter fallback at Layout.swift:358:
  `func f() {` and `return 1` vote, so `voting` is never empty there (Not covered, item 8).
- Layout.render no finite voter edge, Layout.swift:366: LayoutTests.swift:351-362.
- Layout.render non-finite line origin, Layout.swift:371-377: LayoutTests.swift:316-326.
- Layout.render maxIndent cap, Layout.swift:377: LayoutTests.swift:84-87, 272-285, 301-312.
- Layout.textParts fence open, close and trailing fence, Layout.swift:397-401:
  LayoutTests.swift:16-28, 44-56.
- ReadCoverage.unread drops unusable probe boxes, ReadCoverage.swift:28:
  ReadCoverageTests.swift:137-149.
- ReadCoverage.unread null intersection, ReadCoverage.swift:31: ReadCoverageTests.swift:98-103.
- ReadCoverage.unread half-area boundary, ReadCoverage.swift:33: ReadCoverageTests.swift:129-134.
- ReadCoverage.usable non-finite fields, ReadCoverage.swift:53: ReadCoverageTests.swift:137-149.
- ReadCoverage.usable overflowing area, ReadCoverage.swift:55: ReadCoverageTests.swift:142
  (the greatestFiniteMagnitude box).
- ReadCoverage.unionArea overlap merge and disjoint spans, ReadCoverage.swift:62-81:
  ReadCoverageTests.swift:81-96.
- ReadCoverage.isThin nil probe, ReadCoverage.swift:44: ReadCoverageTests.swift:119-120.
- ReadCoverage.isThin minProbe floor, ReadCoverage.swift:46: ReadCoverageTests.swift:117-118.
- ReadCoverage.isThin minShare boundary, ReadCoverage.swift:48: ReadCoverageTests.swift:113-121.

## Not covered

Ranked by how likely a wrong answer would matter. Each item names the source file:line, the grep
or test file that found no match, and a one-line test idea.

1. Layout.render skips an out-of-range run silently, Layout.swift:351
   (`for run in runs where run.lowerBound >= 0 && run.upperBound <= s.count`). Grep
   `render\(.*runs:` over Tests/CheapshotPortableTests matches only in-bounds runs
   (LayoutTests.swift:280, 309, 374, 613), and the oracle passes `monospaceRuns` output, so the
   guard's false arm never runs.
   Test idea: `Layout.render(lines, runs: [-1..<2, 2..<99])` on two lines leaves both unfenced.

2. Layout.render skips a run with no evidence at all, Layout.swift:358-359
   (`guard !voting.isEmpty else { continue }` after the cellWidth fallback). No test passes an
   explicit run made only of lines under `minimumVotingChars` with no measured width, so the
   `continue` is never taken. The oracle's runs always come from detected voters.
   Test idea: render a run holding one 3-character line with a zero-width box and assert it stays
   unfenced and unindented.

3. Layout.cellWidth falls back when the measured cell is zero or negative, Layout.swift:92
   (`if let measured = line.cellWidth, measured > 0`). Grep `cellWidth:` over
   Tests/CheapshotPortableTests shows only 8, positive fixture cells, or nil, so the false arm is
   never taken.
   Test idea: a 20-character line with `cellWidth: 0` and a 200 px box returns 10.

4. ReadCoverage.usableCount has no test, ReadCoverage.swift:39. Grep `usableCount` over
   Tests/CheapshotPortableTests finds no match; it is public and only called from production code.
   Test idea: a probe of one good box plus `.null`, `.zero` and a NaN box counts 1.

5. ReadCoverage.usable overflow arm for maxX/maxY, ReadCoverage.swift:55. The existing overflow
   fixture (ReadCoverageTests.swift:142) overflows the area product first, so
   `s.maxX.isFinite`/`s.maxY.isFinite` are never the failing test.
   Test idea: `CGRect(x: 1e308, y: 0, width: 1e308, height: 1e-300)` returns nil from `usable`.

6. ReadCoverage.unread zero-area intersection, ReadCoverage.swift:31
   (`i.width <= 0 || i.height <= 0`). Every fixture either overlaps or is disjoint, and the
   disjoint case exits at `i.isNull`, so a read box that only touches a probe box at its edge is
   never exercised (the review checked the `rows` fixtures: their 5 px gaps and at most 4 px of
   padding never make two boxes share an edge). Whether a touching pair takes the
   `i.width <= 0` arm or the `i.isNull` arm depends on how the platform's `intersection` treats
   a shared edge, so the test should assert the outcome, not the arm.
   Test idea: probe `(0, 0, 100, 10)` against read `(100, 0, 50, 10)` leaves the probe unread.

7. Layout.readingOrder final tie-break, Layout.swift:244 (`return p.top < q.top`). This arm is
   executed by the oracle fuzz, which reuses an origin on some lines
   (LayoutMainOracleTests.swift:77-80), but the oracle compares the live code with
   Frozen/LayoutMainCE8487D.swift, a copy of the same comparator, so no test asserts what the
   tie-break should produce.
   Test idea: two lines with the same left edge and tops 0 and 3 under a 16 px pitch assert the
   earlier top sorts first.

8. Layout.render's no-voter fallback, Layout.swift:358
   (`if voting.isEmpty { voting = run.compactMap { ... cellWidth ... } }`). This is the documented
   second-OCR-pass case (Layout.swift:355-357): a run detected on the first pass is rendered
   verbatim after its text was rewritten, and none of the new lines votes. Every explicit-run
   test (LayoutTests.swift:280, 309, 374) holds at least one voting line, and `render(lines)`
   only passes `monospaceRuns` output, which always has voters, so the true arm never runs in
   Tests/CheapshotPortableTests. Added by the review; it was listed as Covered.
   Test idea: `render(lines, runs: [0..<3])` on three 20-character lines with `cellVariation: 0.2`
   and box cells of 8 px stays fenced and indents from the 8 px box cell.

9. Layout.render's NaN indent guard, Layout.swift:376 (`!cells.isNaN`). The builder listed it as
   unreachable on the premise that the cell is always positive and finite; it is not. A voter
   whose box is narrower than its character count can represent gives a cell of 0
   (`cellWidth` at Layout.swift:94 divides `bbox.width` by the count, and
   `CGFloat.leastNonzeroMagnitude / 4` rounds to 0 while `bbox.width > 0` still holds), and an
   explicit run of such lines makes `(lo - minX) / cell` equal `0 / 0`. Grep `leastNonzero` over
   Tests/CheapshotPortableTests finds no match. Added by the review.
   Test idea: `render(lines, runs: [0..<3])` on three `abcd` lines of width
   `CGFloat.leastNonzeroMagnitude` keeps all three fenced at indent 0 without trapping.

10. Defensive arms no input can reach. Listed so they are not chased with a contrived fixture:
   - Layout.swift:110, the `: 1` arm of `m > 0 ? m : 1`; heights are filtered to positive values,
     so the median is always positive.
   - Layout.swift:232, `guard !r.isNaN`; a finite `y` over a positive, non-NaN pitch cannot be NaN.
   - Layout.swift:175, the finite `hi < lo` case; `edges` standardizes a negative size, so a finite
     span always has `hi >= lo`, and the unplaced bucket is reached only through non-finite edges.
   - ReadCoverage.swift:66, the `x1 > x0` false arm; `Set` deduplicates the x edges before the
     sorted pair is walked.

## Follow-ups

- Add the nine tests above as one file per source area: `Tokens` needs none, the Layout items
  (1, 2, 3, 7, 8, 9) belong in LayoutTests.swift next to the explicit-runs tests, and the three
  ReadCoverage items in ReadCoverageTests.swift next to `testDegenerateBoxesNeverTrapOrCount`.
- Do not add fixtures for the four unreachable arms in item 10. They are documented as defensive
  and a test would only pin today's arithmetic.
- Write item 8 first: it is the only gap on a path production takes on purpose (the second OCR
  pass in `OCR.recognizeLayout`), and today no Portable test pins what that path renders. Item 7
  (the tie-break) is next: a real capture could produce an order the suite cannot contradict,
  and reading order decides the order of the text output (masking paints every line either way).
- No source change is needed. Every gap is a missing test, not a defect found by this read.
