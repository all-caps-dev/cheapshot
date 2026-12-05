# Review of PR #167: `--json` no longer crashes on a NaN or huge PDF bbox edge (CHE-229)

Advisory review of squash commit `f19932af`, merged. Nothing here ships code; no source or test
file was changed. Read the commit with `git log -p -1 f19932af`, the current tree at `566127e3`,
and the tests the commit added.

**Evidence.** The morning review checked every citation against `f19932af` and `566127e3`
(Runner.swift is unchanged between them) and reran the CoreGraphics and Foundation behaviour the
risks rely on in a standalone probe that copies `jsonBBox`, `jsonEdge` and `Masker.painted`: an
off-canvas padded box intersects to `CGRect.null` (origin infinite), `Int` of its `minX` traps
(SIGTRAP, exit 133), `Double("nan")` and `Double("inf")` parse, `JSONSerialization` rejects a NaN
or infinite number, and a `3e9` edge serializes as `3000000000` under main's conversion but
`[0, 0, 0, 0]` under `jsonBBox`. The mask and video paths were not driven end to end: they need
Vision OCR or ffmpeg input, so those failure scenarios are read from the code, not measured.

**Scope.** `CLI.lineJSON` and the new `jsonBBox`/`jsonEdge` helpers in
`Sources/CheapshotCLI/Runner.swift`, the `LineJSONEdgeTests` the commit added, and two questions:
can any other non-finite or huge numeric input still trap `--json`, and is any box silently
changed.

**TLDR:** The named crash is closed for the line lane: a NaN, infinite or 1e300 bbox edge now
serializes as `[0, 0, 0, 0]` and ordinary boxes round as before. Two unchecked integer
conversions in `--json` paths can still trap (`cheapshot mask`'s box at Runner.swift:548 and the
video timestamp at VideoTranscriber.swift:86), a non-finite confidence fails the whole payload
rather than crashing, and the fix silently zeroes finite boxes whose edge is at or past
Int32.max, where main on a 64-bit build reported the exact coordinate. No redaction or paint
changes. Verdict: sound with follow-ups.

## Summary

The commit replaces the unchecked `Int(...)` in `lineJSON` (Runner.swift:161) with `jsonBBox`
(Runner.swift:174-180) and `jsonEdge` (Runner.swift:187-193). `jsonBBox` judges the rect whole:
if any edge is non-finite, or finite with `abs(edge) >= Int32.max`, it returns `[0, 0, 0, 0]`
(Runner.swift:176-178). Otherwise it maps each edge through `jsonEdge`, which rounds and clamps
anything at or past an Int32 end to that end (Runner.swift:190-191), so `Int(_:)` only sees a
value strictly inside the Int32 range. That closes the CHE-229 trap for the PDF text lane, whose
`PDFSelection.bounds(for:)` boxes reach `lineJSON` unfiltered (PDFSource.swift:189-191,
PDFSource.swift:197).

`LineJSONEdgeTests` adds seven tests: NaN x (LineJSONEdgeTests.swift:26-33), huge finite x and y
(LineJSONEdgeTests.swift:37-44), infinite width (LineJSONEdgeTests.swift:48-55), NaN height
(LineJSONEdgeTests.swift:58-64), the helper's ends (LineJSONEdgeTests.swift:68-75), a negative
infinite origin (LineJSONEdgeTests.swift:78-82), and the ordinary box (LineJSONEdgeTests.swift:85-91).
On main the NaN and 1e300 cases crash the process, so the red state is a crash, not a failure
count (LineJSONEdgeTests.swift:6-10). The ordinary-box expectation matches the existing
`RunnerTests` pin (RunnerTests.swift:449-459), and both keep `[10, 21, 110, 37]`, so in-range
boxes round as before.

The change does not touch text, `n`, `confidence` or the redaction path, so it cannot redact or
paint less than main. The box is metadata only.

Two other numeric inputs in `--json` paths still use unchecked integer conversions: the mask
command's painted box (Runner.swift:548) and the video segment timestamp (VideoTranscriber.swift:86).
Neither was in the commit's changed lines, and both are low likelihood, but they are the same
crash class. A non-finite confidence is handled differently: it does not trap, but it makes
`JSONSerialization` reject the payload (Output.swift:107), so the run exits 1 and every other
result is lost (Runner.swift:209-212). Finally, the fix's threshold silently changes boxes that
main reported: on a 64-bit build main's `Int(edge.rounded())` only trapped past Int.max, while
the new guard zeroes anything at or past Int32.max (Runner.swift:176).

## Correctness risks

1. **`cheapshot mask --json` can still trap on a painted box edge (low).** The mask JSON branch
   builds `[Int(r.minX), Int(r.minY), Int(r.maxX), Int(r.maxY)]` with no guard
   (Runner.swift:545-548). `Masker.painted` pads the box and intersects it with the canvas
   (Masker.swift:610-615); when the padded box does not intersect the canvas the intersection is
   `CGRect.null`, whose origin is positive infinity, and `Int(infinity)` traps. `Masker.paint`
   already skips that empty rect (Masker.swift:631-632); only the JSON branch converts it. A
   non-finite line box would reach the same path through `Masker.renderedBoxes`, which copies
   `lines[i].bbox` into a `MaskBox` unchecked (Masker.swift:264). Failure
   scenario: a box wholly left of the canvas, for example `CGRect(x: -50, y: 0, width: 10,
   height: 10)` on a 100 by 100 image. `painted` pads it to x -54 through -36, the intersection is
   null, and `mask --json` traps on the conversion after it has
   already written the copy (Runner.swift:528-531) and the allow entry (Runner.swift:537-540), so
   the caller gets a signal exit and leftover files. Vision normally keeps boxes on-canvas, which
   is why this is rated low; the PDF text lane is not involved because `mask` reads a `CGImage`.

2. **Video `--json` still traps on a non-finite timestamp (low).** `VideoTranscriber.stamp` does
   `Int(seconds.rounded())` unchecked (VideoTranscriber.swift:86). `runVideo` calls it while
   building the text body (Runner.swift:972) and again for the `stamp` field (Runner.swift:975),
   both before serialization. Frame times come from ffmpeg metadata parsed with `Double(...)`
   (FFmpegFrameSource.swift:134), and `Double("nan")` and `Double("inf")` both succeed. Failure
   scenario: an ffmpeg metadata line reading `pts_time:nan` makes the video run trap for both the
   text and the `--json` output. A missing time is normally written `N/A`, which `Double` rejects
   and the parser skips, so this is rare. A non-finite `time` value that reached the JSON object
   would instead be rejected by `JSONSerialization` and fail the run with exit 1, not a crash
   (Output.swift:107).

3. **A non-finite confidence fails the whole payload instead of crashing (low).** `lineJSON`
   emits `Double(l.confidence)` unchecked (Runner.swift:162). If that value is NaN or infinite,
   `JSONSerialization.isValidJSONObject` returns false (Output.swift:107), `emit` prints
   "--json payload is not a valid JSON object" and returns false (Runner.swift:209-212), and the
   run exits 1 with no results at all. Failure scenario: one `RenderedLine` built with a NaN
   confidence discards every other line and page in the payload. Vision's confidence is finite in
   practice and the PDF text lane hard-codes 1.0 (PDFSource.swift:197), so this is a defensive
   gap, not a live bug. It is fail-closed rather than a trap.

4. **Finite boxes at or past Int32.max are silently zeroed (low).** The guard rejects a rect
   when any edge has `abs(edge) >= Int32.max` (Runner.swift:176), and returns all four edges as
   zero. Main's `Int(edge.rounded())` on a 64-bit build only trapped past `Int.max` (about
   9.2e18), so a box with one edge in the Int32.max to Int.max band was reported exactly before
   and is `[0, 0, 0, 0]` now. Failure scenario: a PDF text-lane box at `x = 3_000_000_000` (a
   finite, representable coordinate) used to serialize as `3000000000` and now serializes as 0.
   No real page reaches that band, since the PDF spec caps a page at 14,400 points
   (PDFSource.swift:99-104), so the practical exposure is small. The same guard also zeroes the
   whole box when only one edge is bad, discarding three usable coordinates; the commit documents
   that choice (Runner.swift:169-173), and `PDFLayerBoxes` uses the same `.zero` convention for
   no usable bounds (PDFLayerBoxes.swift:54-56). A consumer still cannot tell a zeroed invalid box
   from a genuine degenerate box at `[0, 0, 0, 0]`, so the convention is ambiguous even though it
   is consistent. Nothing about redaction or painting changes.

## Test gaps

1. No test covers the silent-change band: a finite edge at or past Int32.max but below Int.max.
   The huge-edge test uses 1e300 (LineJSONEdgeTests.swift:37-44), which main would trap on, so it
   does not exercise the new Int32 threshold at Runner.swift:176. A case such as
   `CGRect(x: 3e9, y: 0, width: 10, height: 10)` would pin the actual behaviour change.

2. No test sits exactly on the boundary through `jsonBBox`. An edge equal to `Int32.max` or
   `Int32.min` is zeroed by the guard at Runner.swift:176, and no test pins that. `jsonEdge`'s own
   clamps (Runner.swift:190-191) are pinned only with infinities and 1e300
   (LineJSONEdgeTests.swift:69-72), not with a value exactly at an Int32 end.

3. No test passes `CGRect.null` to `jsonBBox` (Runner.swift:174). The infinite-edge tests cover
   individual infinite edges, but not the null rect's shape of infinite origin and zero size.

4. No end-to-end test drives `run(["--json", ...])` with a PDF whose text-lane box is non-finite
   or huge. The new tests call `CLI.lineJSON` and `Output.json` directly
   (LineJSONEdgeTests.swift:26-64), while the crash came from PDFKit through
   `PDFSelection.bounds(for:)` (PDFSource.swift:189-191). A fixture at the Pipeline to CLI seam
   would catch a regression in how the box is produced, though crafting a NaN selection box in a
   PDF is awkward, so the direct unit test is a reasonable stand-in.

5. No test of a NaN or infinite confidence through `lineJSON` (Runner.swift:162). The serializer's
   rejection of a NaN number is pinned on its own (RunnerTests.swift:668, Output.swift:107), but
   no test shows that one bad line confidence fails the whole `--json` run. The line tests use
   finite confidences only (LineJSONEdgeTests.swift:13, RunnerTests.swift:453).

6. No test of the mask `--json` box path with an off-canvas or non-finite box (Runner.swift:548).
   The mask JSON tests assert counts, modes and error objects, never a `bbox` value
   (MaskTests.swift:121-127, MaskTests.swift:260-262, MaskTests.swift:558-564).

7. No test of `VideoTranscriber.stamp` with a non-finite time (VideoTranscriber.swift:86). The
   stamp tests use finite times only (VideoTranscriberTests.swift:107-108,
   VideoDedupeTests.swift:84-86), and the ffmpeg stub prints only finite `pts_time` values
   (FFmpegExtractStubTests.swift:40-41), so a `pts_time:nan` line is never fed to the parser.

8. No test serializes a multi-line payload that mixes one zeroed line with ordinary lines. The
   edge tests build a single-line payload (LineJSONEdgeTests.swift:32), so the interaction of a
   zeroed line with the rest of a real result is not covered.

## Follow-ups

1. **Route the mask JSON box through the new helper.** Replace the unchecked conversions at
   Runner.swift:548 with `jsonBBox(r)`, which already returns `[0, 0, 0, 0]` for a null or
   non-finite painted rect (Runner.swift:174-180). Alternatively, skip boxes whose painted rect is
   empty before converting. Add a `mask --json` test with a box wholly off-canvas. This closes
   Correctness risk 1.

2. **Sanitize confidence before serialization.** In `lineJSON` (Runner.swift:162), clamp a
   non-finite confidence to 0 or 1, or drop the line, so one bad confidence cannot discard the
   whole payload. Add the NaN-confidence test from Test gap 5. This closes Correctness risk 3.

3. **Guard the video timestamp.** At VideoTranscriber.swift:86, return a fixed stamp such as
   "00:00" when `seconds` is not finite, and skip non-finite times at the parse in
   FFmpegFrameSource.swift:134. Add the stamp test from Test gap 7. This closes Correctness risk 2.

4. **Decide the zeroing threshold on purpose.** If exact coordinates above Int32.max matter,
   guard against `CGFloat(Int.max)` on 64-bit instead of `Int32.max` (Runner.swift:176), or clamp
   per edge and keep the usable ones. Otherwise, state in the `--json` documentation that a box
   with any edge at or past Int32.max is reported as `[0, 0, 0, 0]` and cannot be told apart from
   a genuine zero box. This addresses Correctness risk 4 and Test gaps 1 and 2.

5. **Add the missing tests** listed above: the 3e9 band, the exact Int32 boundaries, `CGRect.null`,
   the PDF-seam run, the NaN confidence, the mask box, the video stamp, and a mixed-line payload.

6. **Add a CHANGELOG entry.** The commit merged without one, and the current tree still has no
   CHE-229 entry, while other fixes in the same release have entries under Unreleased: the
   "### Fixed" list starts at CHANGELOG.md:39 (for example CHANGELOG.md:41), and the sibling crash
   fix CHE-179, the same `Int(_:)` trap in `Layout.readingOrder`, is logged under "### OCR" at
   CHANGELOG.md:86. This
   job's file list excludes CHANGELOG.md, so hand it to whoever owns the changelog.

## Verdict

sound with follow-ups

The named CHE-229 crash is closed for the line lane: a NaN, infinite or 1e300 bbox edge now
serializes as `[0, 0, 0, 0]`, ordinary boxes round exactly as main did, and no redaction or
painting behaviour changes. The remaining crash paths are pre-existing and outside the changed
lines: the mask JSON box (Runner.swift:548) and the video stamp (VideoTranscriber.swift:86), both
low likelihood, with a non-finite confidence failing the payload closed rather than trapping. The
one deliberate behaviour change is the silent zeroing of finite boxes at or past Int32.max
(Runner.swift:176), which no real page reaches but which a consumer cannot distinguish from a
genuine zero box. Fix the mask box and the confidence path first, then decide the threshold and
add the boundary tests.
