# Notes: Layout.swift algorithms and their invariants (CHE-637)

Read-only reading guide for `Sources/CheapshotPortable/OCR/Layout.swift`. This note adds no
source or test change. The card named `Sources/CheapshotCore/OCR/Layout.swift`,
but the file lives in the portable target at `Sources/CheapshotPortable/OCR/Layout.swift`, which is
where every citation below points. Built against origin/main `a63fa96d`; checked in review against
the current tree, origin/main `e5a2ec19`. `Layout.swift`, `Masker.swift` and `Pipeline.swift` did not
change between the two; `OCR.swift` gained 22 lines above the cited code in #231 (the read budget),
so its citations below are given at `e5a2ec19`.

## Summary

`Layout` is pure geometry over OCR boxes. It takes `[OCRLine]` (text plus a `bbox` and optional
Vision word-box measurements, `Sources/CheapshotPortable/OCR/Layout.swift:9-25`) and produces
`[RenderedLine]` (numbered, indented, fence-flagged, `Sources/CheapshotPortable/OCR/Layout.swift:43-52`),
plus the flat text and text parts built from them (`Sources/CheapshotPortable/OCR/Layout.swift:386-403`).
Nothing here reads pixels, calls Vision or touches the network; it is arithmetic and sorting only
(`Sources/CheapshotPortable/OCR/Layout.swift:54-56`).

Its job in the pipeline: group lines into columns and sort them column-major
(`Sources/CheapshotPortable/OCR/Layout.swift:164-210`), detect fixed-width runs from per-character
cell width (`Sources/CheapshotPortable/OCR/Layout.swift:257-336`), then fence and indent those runs
(`Sources/CheapshotPortable/OCR/Layout.swift:338-383`). The OCR path calls `sorted`, `monospaceRuns`
and `render` in that order, detecting runs once on the first pass and rendering with those ranges
verbatim (`Sources/CheapshotCore/OCR/OCR.swift:170-199`). `Masker` reuses `sorted` and `textParts`
so its paint pass reads exactly the lines and fence slots the text output prints
(`Sources/CheapshotCore/Mask/Masker.swift:235`, `Sources/CheapshotCore/Mask/Masker.swift:286`), and
the pipeline's redaction runs over `Layout.text` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:376`).

TLDR: the file is a deterministic box-geometry pass: column grouping, run detection, fencing and
indentation, written so no malformed box can trap the process and so every rendered line is kept
for masking.

## Functions

Each entry gives what the function computes, its algorithm, and where the code sits.

- `cellWidth(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:89-95`). Returns the per-character
  cell width for one line: nil below `minimumVotingChars` (`Sources/CheapshotPortable/OCR/Layout.swift:79`,
  `Sources/CheapshotPortable/OCR/Layout.swift:91`), the measured `cellWidth` field when it is
  positive (`Sources/CheapshotPortable/OCR/Layout.swift:92`), otherwise `bbox.width / text.count`
  (`Sources/CheapshotPortable/OCR/Layout.swift:93-94`). The measured field wins because whole-line
  width over string length is skewed by inserted spaces and corrected tokens
  (`Sources/CheapshotPortable/OCR/Layout.swift:86-88`).

- `vote(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:100-103`). Returns the cell width a line
  contributes to run detection, or nil. A line whose own word widths vary above
  `maxWordVariation` (0.08, `Sources/CheapshotPortable/OCR/Layout.swift:69`) does not vote
  (`Sources/CheapshotPortable/OCR/Layout.swift:101`); otherwise it defers to `cellWidth`
  (`Sources/CheapshotPortable/OCR/Layout.swift:102`). Lines with no word-box measurement keep the
  pre-measurement behaviour (`Sources/CheapshotPortable/OCR/Layout.swift:99`).

- `rowPitch(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:106-111`). Median positive line
  height across the input, falling back to 1 for empty or degenerate input
  (`Sources/CheapshotPortable/OCR/Layout.swift:108-110`). Used to turn `columnGap` (1.5,
  `Sources/CheapshotPortable/OCR/Layout.swift:72`) into a pixel gap (`Sources/CheapshotPortable/OCR/Layout.swift:166`)
  and to quantize rows (`Sources/CheapshotPortable/OCR/Layout.swift:222`).

- `edges(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:130-136`) and `storedEdges(_:)`
  (`Sources/CheapshotPortable/OCR/Layout.swift:140-147`). Return a box's left, right and top edges.
  On Apple platforms `edges` returns CoreGraphics' `minX`, `maxX` and `minY` unchanged
  (`Sources/CheapshotPortable/OCR/Layout.swift:131-132`); where CoreGraphics is absent it uses
  `storedEdges`, which standardizes a negative size first and then adds
  (`Sources/CheapshotPortable/OCR/Layout.swift:143-146`). Every edge read in the file goes
  through `edges` rather than `minX`/`maxX` (widths and heights are still read straight from
  `bbox`, in `cellWidth` and `rowPitch`, `Sources/CheapshotPortable/OCR/Layout.swift:93`,
  `Sources/CheapshotPortable/OCR/Layout.swift:107`) (`Sources/CheapshotPortable/OCR/Layout.swift:174`,
  `Sources/CheapshotPortable/OCR/Layout.swift:238`, `Sources/CheapshotPortable/OCR/Layout.swift:305`,
  `Sources/CheapshotPortable/OCR/Layout.swift:310`, `Sources/CheapshotPortable/OCR/Layout.swift:323`,
  `Sources/CheapshotPortable/OCR/Layout.swift:366`, `Sources/CheapshotPortable/OCR/Layout.swift:370`),
  because corelibs `minX` turns a finite left edge into NaN when the width is NaN, which moves
  reading order and shifts indents (`Sources/CheapshotPortable/OCR/Layout.swift:121-127`).

- `columns(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:164-205`). Groups line indices into
  columns. It drops non-finite spans into `unplaced` (`Sources/CheapshotPortable/OCR/Layout.swift:173-176`),
  sorts remaining spans by left edge (`Sources/CheapshotPortable/OCR/Layout.swift:180`), merges any
  span overlapping or closer than `columnGap * rowPitch` into the group so far
  (`Sources/CheapshotPortable/OCR/Layout.swift:181-186`), then treats a group as a real column only
  at `minimumColumnLines` lines or more (`Sources/CheapshotPortable/OCR/Layout.swift:188`). Fewer
  than two real columns returns the whole-frame reading order (`Sources/CheapshotPortable/OCR/Layout.swift:189`).
  Non-column groups merge into the nearest real column, ties going to the leftmost
  (`Sources/CheapshotPortable/OCR/Layout.swift:192-202`), and unplaced lines ride with the rightmost
  column (`Sources/CheapshotPortable/OCR/Layout.swift:203`). Each bucket is then sorted by
  `readingOrder` (`Sources/CheapshotPortable/OCR/Layout.swift:204`).

- `sorted(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:208-210`). Flattens the column buckets
  back into `OCRLine` values, columns left to right (`Sources/CheapshotPortable/OCR/Layout.swift:209`).

- `readingOrder(_:in:)` (`Sources/CheapshotPortable/OCR/Layout.swift:221-246`). Sorts one column's
  indices by a quantized row, then left edge, then raw top (`Sources/CheapshotPortable/OCR/Layout.swift:236-245`).
  `row(_:)` rounds `y / pitch` and clamps it to ±`rowLimit` (`Sources/CheapshotPortable/OCR/Layout.swift:84`,
  `Sources/CheapshotPortable/OCR/Layout.swift:229-234`); non-finite y sorts last as `Int.max`
  (`Sources/CheapshotPortable/OCR/Layout.swift:230`). `left(_:)` maps a non-finite left edge to
  infinity so it sorts last within its row (`Sources/CheapshotPortable/OCR/Layout.swift:235`).

- `median(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:248-251`). Middle value for an odd
  count, mean of the two middle values for an even count (`Sources/CheapshotPortable/OCR/Layout.swift:250`).

- `isTight(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:257-262`). True when `(max - min) /
  median` of the widths is within `monospaceTolerance` (0.03, `Sources/CheapshotPortable/OCR/Layout.swift:64`),
  and false for a non-positive median (`Sources/CheapshotPortable/OCR/Layout.swift:260`). The whole
  spread is measured, not the newest width against a running median, so a run cannot drift
  (`Sources/CheapshotPortable/OCR/Layout.swift:253-256`).

- `monospaceRuns(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:289-336`). Scans lines in the
  given order, collecting voters whose combined widths stay tight (`Sources/CheapshotPortable/OCR/Layout.swift:321-333`),
  and emits a run per tight stretch (`Sources/CheapshotPortable/OCR/Layout.swift:297-319`). `emit`
  requires `minimumVotingLines` voters (3, `Sources/CheapshotPortable/OCR/Layout.swift:74`,
  `Sources/CheapshotPortable/OCR/Layout.swift:298`) and computes the run's cell width as the median
  of its voters' widths and its span from the voters' edges (`Sources/CheapshotPortable/OCR/Layout.swift:299-301`).
  A non-voting interior line that overruns the voters' right edge splits the run at that line
  (`Sources/CheapshotPortable/OCR/Layout.swift:308-315`); a trailing non-voter may join only while
  it sits within half a cell of both edges (`Sources/CheapshotPortable/OCR/Layout.swift:304-307`,
  `Sources/CheapshotPortable/OCR/Layout.swift:316-318`).

- `render(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:338-341`). Sorts the input and detects
  runs, then delegates to the two-argument render (`Sources/CheapshotPortable/OCR/Layout.swift:339-340`).

- `render(_:runs:)` (`Sources/CheapshotPortable/OCR/Layout.swift:347-383`). Takes lines as already
  sorted and runs verbatim (`Sources/CheapshotPortable/OCR/Layout.swift:344-346`). It numbers every
  line (`Sources/CheapshotPortable/OCR/Layout.swift:348-350`), ignores runs outside the input
  (`Sources/CheapshotPortable/OCR/Layout.swift:351`), takes the cell width and left origin from
  voting lines only (`Sources/CheapshotPortable/OCR/Layout.swift:354-366`), falls back to
  `cellWidth` when a requested run has no voter (`Sources/CheapshotPortable/OCR/Layout.swift:358`),
  and prepends `round((lo - minX) / cell)` spaces clamped to 0...`maxIndent` (40,
  `Sources/CheapshotPortable/OCR/Layout.swift:80`, `Sources/CheapshotPortable/OCR/Layout.swift:376-377`).
  Lines in a run are flagged `fenced` (`Sources/CheapshotPortable/OCR/Layout.swift:379`).

- `text(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:386-388`). Joins the parts with newlines
  (`Sources/CheapshotPortable/OCR/Layout.swift:387`).

- `textParts(_:)` (`Sources/CheapshotPortable/OCR/Layout.swift:393-403`). Emits each rendered line
  with its index and the ``` fence lines with a nil index, opening and closing around fenced
  stretches and closing a trailing fence (`Sources/CheapshotPortable/OCR/Layout.swift:396-402`).

## Invariants

These are the properties the code is written to keep. Each names the code that enforces it.

1. Reading order within a column is a total order on `(row, left edge, top)` for lines with a
   finite top, so it cannot depend on input order except between lines whose three keys are all
   equal. Rows are quantized per column
   before comparison, which removes the intransitivity of comparing raw `minY` against a tolerance
   (`Sources/CheapshotPortable/OCR/Layout.swift:212-220`); ties fall through row, left edge, then
   top (`Sources/CheapshotPortable/OCR/Layout.swift:241-244`). Non-finite y and x are given explicit
   last positions rather than left to sort stability (`Sources/CheapshotPortable/OCR/Layout.swift:230`,
   `Sources/CheapshotPortable/OCR/Layout.swift:235`). Pinned by
   `Tests/CheapshotPortableTests/LayoutTests.swift:138` (`testSortedIsATotalOrderOnDenseInput`).
   The last tiebreak compares raw top (`Sources/CheapshotPortable/OCR/Layout.swift:244`), so lines
   whose top is non-finite all share row `Int.max` and are not totally ordered among themselves;
   see Open questions.

2. No conversion to `Int` can trap. The row conversion clamps finite values to ±`rowLimit` and
   parks non-finite ones at `Int.max` (`Sources/CheapshotPortable/OCR/Layout.swift:84`,
   `Sources/CheapshotPortable/OCR/Layout.swift:229-234`); the indent conversion clamps to
   `0...maxIndent` before converting and tests the edges rather than the count
   (`Sources/CheapshotPortable/OCR/Layout.swift:376-377`). The comment records that `Int(_:)` traps
   on NaN and on finite values past the Int range (CHE-179) (`Sources/CheapshotPortable/OCR/Layout.swift:223-228`,
   `Sources/CheapshotPortable/OCR/Layout.swift:368-375`). Pinned by
   `Tests/CheapshotPortableTests/LayoutTests.swift:247` and `Tests/CheapshotPortableTests/LayoutTests.swift:259`.

3. All geometry comes from `edges`, never raw `minX`/`maxX`/`minY`, so Apple output is
   CoreGraphics' own and the portable path reproduces it (`Sources/CheapshotPortable/OCR/Layout.swift:113-129`).
   The stored-field form is pinned against CoreGraphics by
   `Tests/CheapshotPortableTests/LayoutMainOracleTests.swift:159` (`testEdgesAreCoreGraphicsEdges`),
   and whole-output parity against main by `Tests/CheapshotPortableTests/LayoutMainOracleTests.swift:191`.

4. A line is evidence only when it is long enough and internally consistent. `cellWidth` requires
   `minimumVotingChars` (4) (`Sources/CheapshotPortable/OCR/Layout.swift:79`,
   `Sources/CheapshotPortable/OCR/Layout.swift:91`), and `vote` vetoes any line whose word widths
   vary above 0.08 (`Sources/CheapshotPortable/OCR/Layout.swift:69`,
   `Sources/CheapshotPortable/OCR/Layout.swift:101`). A run needs at least 3 voters
   (`Sources/CheapshotPortable/OCR/Layout.swift:74`, `Sources/CheapshotPortable/OCR/Layout.swift:298`),
   so two tight lines are not a code block (`Tests/CheapshotPortableTests/LayoutTests.swift:68`).

5. A run's cell width is one fixed-width font, not a drifting average: tightness is measured across
   the whole spread over the median, not against a running median
   (`Sources/CheapshotPortable/OCR/Layout.swift:253-262`), and the tolerance is 0.03
   (`Sources/CheapshotPortable/OCR/Layout.swift:64`), chosen because proportional prose converges
   near 8% (`Sources/CheapshotPortable/OCR/Layout.swift:58-63`).

6. Fence boundaries treat left and right differently on purpose. An interior non-voter splits the
   run only when it overruns the right edge, so a line-number gutter on the left stays a passenger
   (`Sources/CheapshotPortable/OCR/Layout.swift:273-284`, `Sources/CheapshotPortable/OCR/Layout.swift:311`);
   a trailing non-voter must stay inside both edges, so a far-left label under a block does not
   extend it (`Sources/CheapshotPortable/OCR/Layout.swift:281-284`,
   `Sources/CheapshotPortable/OCR/Layout.swift:316-318`). Pinned by
   `Tests/CheapshotPortableTests/LayoutTests.swift:200`, `Tests/CheapshotPortableTests/LayoutTests.swift:226`
   and, for the right-edge split, `Tests/CheapshotPortableTests/LayoutTests.swift:603`
   (`testForeignPaneLineSplitsTheRun`).

7. Indentation is taken from voters only. A non-voting line inside a run cannot shift the block's
   left edge (`Sources/CheapshotPortable/OCR/Layout.swift:280`, `Sources/CheapshotPortable/OCR/Layout.swift:352-366`),
   a non-finite voter edge is filtered out so it cannot zero every indent
   (`Sources/CheapshotPortable/OCR/Layout.swift:363-366`), and with no finite voter edge the run
   indents nothing (`Sources/CheapshotPortable/OCR/Layout.swift:366-377`). Pinned by
   `Tests/CheapshotPortableTests/LayoutTests.swift:332` and `Tests/CheapshotPortableTests/LayoutTests.swift:351`.

8. Explicit runs are honoured verbatim. `render(_:runs:)` re-sorts nothing and re-detects nothing
   (`Sources/CheapshotPortable/OCR/Layout.swift:344-346`), and a requested run is fenced even when
   none of its current lines votes, falling back to `cellWidth` (`Sources/CheapshotPortable/OCR/Layout.swift:355-359`).
   This is what lets the second OCR pass rewrite a run's text without losing its fence
   (`Sources/CheapshotCore/OCR/OCR.swift:171-174`, `Sources/CheapshotCore/OCR/OCR.swift:197-199`).
   Pinned by `Tests/CheapshotPortableTests/LayoutTests.swift:364`
   (`testRenderWithExplicitRunsIgnoresDetection`).

9. A frame becomes multi-column only when at least two groups reach `minimumColumnLines` (3);
   otherwise it is one column and the order is the whole-frame row sort
   (`Sources/CheapshotPortable/OCR/Layout.swift:188-189`). Groups are merged by proximity, not by
   exact overlap, so a ragged right edge stays one pane (`Sources/CheapshotPortable/OCR/Layout.swift:181-186`),
   and stray groups merge into the nearest column rather than becoming their own
   (`Sources/CheapshotPortable/OCR/Layout.swift:159-163`, `Sources/CheapshotPortable/OCR/Layout.swift:192-202`).

10. Every rendered line survives into the text parts exactly once, with its index, and fences carry
    a nil index (`Sources/CheapshotPortable/OCR/Layout.swift:396-402`); `text` is exactly those parts
    joined (`Sources/CheapshotPortable/OCR/Layout.swift:386-388`). Masking reads these same parts
    (`Sources/CheapshotCore/Mask/Masker.swift:286`), so every rendered line is checked for painting
    whatever its fence flag, and a hit that touches a fence line paints the boxed lines on both
    sides of it (`Sources/CheapshotCore/Mask/Masker.swift:280-282`). That is the mechanism that keeps
    fence decisions from making the mask paint less; this file alone does not guarantee it.

## Open questions

- Several lines with a non-finite top in one column. `row(_:)` maps every non-finite top to
  `Int.max` (`Sources/CheapshotPortable/OCR/Layout.swift:230`), so they tie on row; with equal left
  edges the comparator falls to `p.top < q.top` on the raw values
  (`Sources/CheapshotPortable/OCR/Layout.swift:244`). `-infinity < +infinity` is true while a NaN
  top compares false against both, so the comparator is not a strict weak ordering there and the
  relative order of those lines is up to the sort. The non-finite tests use one such line each
  (`Tests/CheapshotPortableTests/LayoutTests.swift:247`, `Tests/CheapshotPortableTests/LayoutTests.swift:259`),
  so nothing pins a mix. Every such line still sorts after all finite rows.

- The tuning provenance for `monospaceTolerance`, `maxWordVariation` and `columnGap`
  (`Sources/CheapshotPortable/OCR/Layout.swift:58-72`) points at "the layout tuning card"
  (`Sources/CheapshotPortable/OCR/Layout.swift:63`), but no file by that name is in `docs/analysis`.
  The measurements themselves are recorded only in the code comments, so a later retune has no
  dataset to re-run against.
- `minimumColumnLines` is set equal to `minimumVotingLines` today while the comment says the two
  questions are tuned apart (`Sources/CheapshotPortable/OCR/Layout.swift:75-78`). Whether they have
  ever been measured separately is not visible in the tree.
- `columnGap` of 1.5 line heights is a single constant for every layout
  (`Sources/CheapshotPortable/OCR/Layout.swift:72`); there is no test that pins the exact boundary
  between "ragged right edge" and "two panes", only the two sides of it
  (`Tests/CheapshotPortableTests/LayoutTests.swift:474`, `Tests/CheapshotPortableTests/LayoutTests.swift:447`).
- `rowLimit` is 2^62 on 64-bit (`Sources/CheapshotPortable/OCR/Layout.swift:81-84`); the comment
  says no real page reaches it, but the exact page height at which two rows would tie is not
  documented.
- `RenderedLine` carries `confidence` through unchanged (`Sources/CheapshotPortable/OCR/Layout.swift:47-49`,
  `Sources/CheapshotPortable/OCR/Layout.swift:348-350`); layout never reads it. Whether a low-confidence
  line should be excluded from voting is a policy question the code does not answer.
- `OCRResult.alternates` is documented as mask-only lines kept out of page text
  (`Sources/CheapshotPortable/OCR/Layout.swift:31-36`); layout receives only `lines`, so the
  alternates never pass through these functions. Whether that is still true after a banded read
  is a question for `Bands` and the mask path, not for this file.
