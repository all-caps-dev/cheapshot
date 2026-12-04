# Review of PR #55: loader decode differences across 8 EXIF orientations (CHE-45)

Advisory review of squash commit `56fb168`, merged. Nothing here ships code; no source or test
file was changed. Read the commit with `git log -p -1 56fb168`, the current tree at `e6b98f94`,
the test the commit added, and the report it writes.

**Scope.** One gated measurement test (`Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift`)
and its report (`docs/measurements/loader-diff-2026-11.md`). The questions: does the measurement
cover all 8 orientations for both decode paths, does the gate keep it out of normal test runs,
and does the report state only what the test measured.

**TLDR:** Coverage and the gate hold: 8 orientations x 5 series x both decode paths, and the test
self-skips unless `CHEAPSHOT_MEASURE_OUT` is set, so `make test` and CI never run it. The report's
measured text is generated from the rows and gated on the pattern it claims. The follow-ups are
that the checked-in table was produced before a later fix to its pixel-read helper, that two guard
columns are recorded but never asserted, and that the JPEG encoder's chroma subsampling is not
recorded, which weakens the "only HEIC" conclusion.

## Summary

The commit adds one test and one report, no source change. The test compares
`ImageLoader.load(path:)` (Sources/CheapshotCore/OCR/ImageLoader.swift:15-18) with a verbatim copy
of the mask loader's pre-CHE-65 decode, ImageIO's thumbnail-with-transform shortcut
(LoaderDiffMeasurementTests.swift:190-212). It builds synthetic 64x48 fixtures with a red block,
a green block and a blue gradient, pre-transforms the stored pixels for each orientation, and
writes the EXIF tag, so a loader that ignores the tag lands on a different picture
(LoaderDiffMeasurementTests.swift:57-100).

Coverage is complete for the question asked. The main loop runs every series over `1...8`
(LoaderDiffMeasurementTests.swift:238-239), and the grey HEIC control does the same
(:296-297). That is 4 formats plus the control, 8 orientations each, 40 rows, and both decode
paths are called on every file (:250-251, :307-308). No orientation is sampled on one path only.

The gate is the same one the two earlier measurement tests use. The test throws `XCTSkip` unless
`CHEAPSHOT_MEASURE_OUT` is set (LoaderDiffMeasurementTests.swift:232-234), before any fixture is
built, so `make test` (Makefile:43) and the CI suite (ci.yml:58) run it as a skip. The CI floor
comment states skipped tests do not count (ci.yml:81), so the skip cannot mask a renamed suite.
The one caveat is that this is an environment variable, not a test-plan exclusion, so a developer
shell that exports it would make a plain `swift test` rewrite the tracked report. No CI job sets
it.

The report is generated from the run, not written by hand, except its provenance line. The
per-series sentences are built from the rows (LoaderDiffMeasurementTests.swift:424-445), the
141 comparison is a branch on the observed maximum (:455-467), and the Explanation is printed
only when every claim in it holds for this run (:495-528). Reading the generator against the
checked-in table, the Reading and Explanation text in
docs/measurements/loader-diff-2026-11.md:60-66 is what the code would emit for that table. So
the measured statements are gated as the commit message says.

## Correctness risks

1. **The table predates a fix to the code that produced it.** The report records c334a04 as the
   measured commit (docs/measurements/loader-diff-2026-11.md:5). At 56fb168:151 the pixel-read
   helper passed `&buf` to `CGContext(data:)` and painted after the initialiser call returned. The
   repo documents that hazard in its own words at ImageLoaderTests.swift:54, "CGContext keeps the
   pointer past init, so create and draw inside one access to buf", and the later commit b23bfca4
   (#65) changed the helper to `withUnsafeMutableBytes` (current tree
   LoaderDiffMeasurementTests.swift:149-159). No commit after `56fb168` touches
   docs/measurements/loader-diff-2026-11.md, so the checked-in 114, 94 and 76 figures have not
   been reproduced on the helper now in main. The values are reasonable and the grey rows are all
   0, but a rerun is the only check.

2. **The provenance line is hand-edited and a rerun overwrites it.** docs:5 says "c334a04, on the
   PR #55 branch" and describes a second rerun at c40a5d8. The generator writes only
   `git rev-parse --short HEAD` (LoaderDiffMeasurementTests.swift:353-378, :473). Running the
   documented rerun command (docs:6) replaces line 5 with whatever HEAD is at that moment and
   drops both sentences, so the record of which commit produced the table is lost silently. This
   is also the one header statement the test did not measure: the c40a5d8 comparison comes from a
   separate run.

3. **The 141 claim is cited but never named.** docs:60 and docs:64 compare the measured 114 with
   "the note's 141-per-channel claim". No file in the repo contains 141 except this document and
   the hard-coded constant in the test (LoaderDiffMeasurementTests.swift:456-466), and the note is
   not linked. A reader cannot check the claim the report is arguing against.

4. **The framing reads as current after CHE-65.** docs:7 says the comparison is against the decode
   "the mask loader used before CHE-65", which is accurate. But the mask path now decodes through
   `ImageLoader.decodeFile` (Sources/CheapshotCore/OCR/ImageLoader.swift:37-41,
   Sources/CheapshotCore/Mask/Masker.swift:60-62), the same decode as the read path, so the
   measured 114 on rotated HEIC no longer describes a live difference between mask and read. A
   reader who skims the table can take it as a present-tense finding. One sentence in the header
   or the Reading would close it.

5. **The Explanation asserts luma and text shape beyond the fixture.** docs:64 says "Luma is the
   same on both paths, so text shape is the same". The test measures that a chroma-free control
   agrees exactly (LoaderDiffMeasurementTests.swift:499-500), which supports luma equality for
   grey content. It does not isolate the luma channel of a colour image, and the fixture has no
   text (LoaderDiffMeasurementTests.swift:57-100), only blocks and a gradient. The section is
   labelled as an inference from the table, so this is a wording risk, not a data risk.

## Test gaps

1. **The orientation guard columns are recorded but never asserted.** `loaderRed` and `thumbRed`
   are written into the table (LoaderDiffMeasurementTests.swift:267-268) and the upright size
   columns alongside them (:261-266). The only assertions are that the PNG and JPEG fixtures
   encoded and that both decodes returned an image (:342-346). Failure scenario: if an encoder
   ever stops writing `kCGImagePropertyOrientation` (set at :138), both decodes see an untagged,
   already-pre-rotated stored image, agree at diff 0, and the doc reads "PNG agreed exactly in all
   8 orientations" while nothing was rotated. The red column would say "no" on orientations 2, 3,
   4, 6, 7 and 8; orientation 5 is a transpose, which keeps the red block top-left, so only its
   upright size columns (48x64, not 64x48) would show it. Either way the run would still pass.
   Asserting that both red columns and both upright size columns are "yes" on every written colour
   row closes it.

2. **JPEG chroma subsampling is neither recorded nor forced.** `writeFixture` sets only the
   orientation and the lossy quality (LoaderDiffMeasurementTests.swift:138-139), and the report
   admits the subsampling is unknown (docs:10, docs:66). Failure scenario: if ImageIO's JPEG
   encoder writes 4:4:4 at both qualities, no JPEG row carries subsampled chroma, so the zero rows
   cannot test the chroma-order reading at all. The sentence "the chroma-order difference shows up
   only in HEIC" (docs:66) is then consistent with the encoder never producing subsampled chroma,
   not with JPEG being immune. The report hedges with "in this run", but the conclusion is not
   attributable to the format from this data.

3. **One fixture size and one colour edge.** The fixture is 64x48 (LoaderDiffMeasurementTests.swift:24-25),
   both dimensions even and multiples of 16, so the odd-dimension chroma edge cases where 4:2:0
   upsampling differs most are never exercised. Every orientation reuses the same layout, so the
   114 is one sample of edge contrast, which the report itself says (docs:64). A 63x47 or 65x49
   fixture per format would test the edge case.

4. **The comparison is against a copy, not a live path.** `thumbnailDecode`
   (LoaderDiffMeasurementTests.swift:190-212) is a verbatim copy of `Masker.loadPixels` at
   d8e1399. It is faithful today: same orientation read, same options, same size check, nil where
   the original threw. After CHE-65 the source it copies no longer exists, so nothing in the repo
   ties the copy to it, and a later edit to the copy would change the historical comparison with
   no test to notice.

## Follow-ups

1. Rerun the measurement on the current helper and confirm the table is unchanged, then regenerate
   the report so its numbers come from the code in main. The command is the one in docs:6.
2. Assert `loaderRed`, `thumbRed` and both upright size columns are "yes" on every written colour
   row, so a dropped orientation tag fails the run instead of producing a vacuous zero.
3. Record the JPEG encoder's chroma subsampling (or force 4:2:0) so the JPEG rows can support the
   chroma-order reading.
4. Add one odd-dimension fixture per format.
5. Name and link the note behind the 141 claim, or drop the comparison.
6. Add one sentence saying the mask path now decodes through `decodeFile` (CHE-65), so the rotated
   HEIC difference is historical, not a live mask-versus-read gap.
7. Make the provenance sentence generated (for example an optional `CHEAPSHOT_MEASURE_NOTE`
   variable) or move the PR-branch note into a paragraph the generator does not overwrite.
8. Keep `thumbnailDecode` marked as a frozen copy of d8e1399, or delete the test once the fold is
   considered settled, so nobody "fixes" the historical decode.

## Verdict

sound with follow-ups

Coverage and the gate are exactly as claimed: all 8 orientations, both decode paths, 5 series,
and a skip that keeps it out of `make test` and CI. The report's measured statements are generated
from the rows and gated on the pattern they assert, so it states what the test measured. Nothing
here changes a shipped behaviour or a redaction path.

The follow-ups are provenance and evidence quality, not wrong numbers: the table was produced
before b23bfca4 fixed the helper that read its pixels, two orientation guard columns are never
asserted, and the JPEG subsampling is unrecorded, so the "only HEIC" conclusion is weaker than it
reads. None of them blocks the merged commit; a rerun plus the red-column and size-column assertion would settle
the first two cheaply.
