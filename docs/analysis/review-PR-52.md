# Review of PR #52: PDFSource.renderCropBox, the crop box at a DPI, upright per /Rotate (CHE-77)

Advisory review of squash commit `8faf733`, merged. Nothing here ships code; no source or test
file was changed. Read the commit with `git log -p -1 8faf733`, the current tree at `e6b98f94`,
and the tests the commit added. The function is unchanged between the commit
(`Sources/CheapshotCore/PDF/PDFSource.swift:208-230`) and the current tree
(`Sources/CheapshotCore/PDF/PDFSource.swift:230-254`), so the citations below use the current
tree, which is the same code.

**Scope.** The crop-box renderer, its side and area caps, its /Rotate handling, its offset-crop
handling, and whether the tests check pixel content or only sizes. The builder reported running
`swift build` and the filtered tests (7 crop-box tests, 17 `PDFLayerBoxesTests`, 8
`PDFPixelSizePinTests`), all passing; the morning review did not rerun them. The /Rotate behaviour
below was measured with a standalone PDFKit script that replays the function's code.

**TLDR:** The renderer is correct for spec-conforming files: offset crop boxes and /Rotate
0/90/180/270 are pinned by pixel probes, not only by sizes, and absurd document boxes fail
closed. A /Rotate that is not a multiple of 90 is safe too: PDFKit rounds it to a quarter turn
before the function reads it (measured). The follow-ups are a pixel-based cap that refuses a
legal 200-inch page at 144 DPI while `pixelSize` accepts it, several untested refusal branches,
and the fact that nothing in production calls the function yet.

## Summary

PR #52 adds `PDFSource.renderCropBox(page:dpi:)` (`Sources/CheapshotCore/PDF/PDFSource.swift:230`),
which reads the page's crop box (`:231`), refuses an empty box or a non-positive or non-finite DPI
(`:232`), computes the raster size from the crop box, swapping width and height for a quarter turn
(`:234-236`), refuses sizes over `maxCropRenderSide` or `maxCropRenderPixels`
(`Sources/CheapshotCore/PDF/PDFSource.swift:214-220`, `:241-242`), allocates an RGBA bitmap
(`:245-248`), fills it white (`:249-250`), applies only the DPI scale (`:251`), and lets
`page.draw(with: .cropBox, to:)` map the crop box and /Rotate onto the context (`:252`). It returns
nil on every refusal, and the doc comment says a caller must refuse the page rather than treat nil
as nothing to paint (`Sources/CheapshotCore/PDF/PDFSource.swift:226-229`).

The commit adds seven tests (`Tests/CheapshotCoreTests/PDFSourceTests.swift:356`, `:373`, `:394`,
`:426`, `:450`, `:479`, `:491`). They do check pixel content, not only sizes: the rotation tests
probe red markers by pixel at four corners (`Tests/CheapshotCoreTests/PDFSourceTests.swift:343`,
`:417-422`), the clip test asserts no blue pixel survives from outside the crop box (`:348`,
`:394-415`), and the offset-crop rotation test does both (`:450-476`). Later tests use the
renderer as the oracle for text-layer boxes: `PDFLayerBoxesTests` compares a padded box against
the bounding box of the rendered ink on all four rotations with an offset crop
(`Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:312-334`).

At HEAD the function has no production caller. `grep -rn renderCropBox Sources/` finds only the
definition and doc comments in `PDFLayerBoxes.swift`
(`Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:6`, `:11`, `:16`, `:34`, `:128-129`); every call
site is in tests.

## Correctness risks

1. **A /Rotate that is not a multiple of 90 relies on PDFKit's rounding (none today,
   unpinned).** `quarterTurned` is true only when the normalised rotation is exactly 90 mod 180
   (`Sources/CheapshotCore/PDF/PDFSource.swift:234`), so a raw 45, 89 or 91 would take the
   unswapped width and height (`:235-236`). It never sees one: PDFKit rounds `page.rotation` to the
   nearest quarter turn and normalises it to 0, 90, 180 or 270, both for the setter and for a file
   whose page dictionary says `/Rotate 45`. Measured on macOS 27.2 with a replay of this function:
   a 300 x 400 pt page with `/Rotate` 45, 89 or 91 reads back 90 and rasters at 400 x 300 with
   the red page fill covering every pixel; 135 reads 180, -90 reads 270, 450 reads 90. So the size
   and the draw agree. ISO 32000 requires /Rotate to be a multiple of 90 anyway. The behaviour
   rests on PDFKit, not on this code, and no test pins it
   (`Tests/CheapshotCoreTests/PDFSourceTests.swift:417-422`,
   `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:315`).

2. **A legal but large page is refused at 144 DPI, while `pixelSize` accepts it (low).**
   `maxCropRenderPixels` is 100,000,000 (`Sources/CheapshotCore/PDF/PDFSource.swift:217-220`), and
   the guard refuses anything over it (`:241-242`). The spec's largest page, 14,400 pt a side
   (200 inches), is 28,800 px a side at 144 DPI, which is 829 megapixels, so `renderCropBox`
   returns nil for a conforming page. `pixelSize` deliberately has no area cap and accepts the
   same page at `renderScale` (2, so also 28,800 px a side; `Sources/CheapshotCore/PDF/PDFSource.swift:99-101`;
   the side-cap pin is `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift:54-63`), and `render`
   then tries that bitmap, which that comment says fails if it cannot be allocated. Each comment
   states its own rule, but neither names the other, so a future caller that renders the crop box
   of a page OCR read can get nil on that page. The cap comment gives the practical ceiling as
   69 x 69 inches at 144 DPI (`Sources/CheapshotCore/PDF/PDFSource.swift:218-219`). With no
   production caller yet (see Summary), this is a design note, not a live failure.

3. **A very low positive DPI returns nil instead of a one-pixel raster (low).** A 300 pt box at
   0.1 DPI is 0.4167 px, which rounds to 0 (`Sources/CheapshotCore/PDF/PDFSource.swift:240`), and
   the `width > 0` guard then refuses it (`:245`). This follows the documented contract
   (`:226-229`), but a caller asking for a thumbnail gets no image, and the DPI test does not
   cover a tiny positive value (`Tests/CheapshotCoreTests/PDFSourceTests.swift:484`).

4. **Rounding can leave a one-pixel white edge (low).** The pixel sides are rounded independently
   (`Sources/CheapshotCore/PDF/PDFSource.swift:240`) and truncated to Int (`:243-244`), while the
   drawing scale is the exact `dpi / 72` (`:233`, `:251`). A crop of 300.4 pt at 144 DPI asks for
   601 px but draws 600.8 px, so the last column is only partly covered (anti-aliased toward the
   white fill). All fixtures use integral boxes
   (`Tests/CheapshotCoreTests/PDFSourceTests.swift:356-369`), so this is untested. It matters only
   if a caller compares raster pixels to exact geometry; masking pads the box anyway.

5. **A crop box offset in the negative direction, or partly outside the media box, is unpinned
   (low).** The renderer trusts `page.draw(with: .cropBox, to:)` to map the crop origin and to clip
   to it (`Sources/CheapshotCore/PDF/PDFSource.swift:252`), and the tests prove that for a crop box
   inside the media box (`Tests/CheapshotCoreTests/PDFSourceTests.swift:394-415`, `:450-476`;
   `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:196-210`, `:312-334`). Every fixture keeps
   the crop inside the media box; no test uses a negative crop origin or a crop that extends past
   the media box, so PDFKit's mapping for those is unverified.

## Test gaps

1. **No non-quarter-turn /Rotate fixture.** The corner table and both loops use only 0, 90, 180
   and 270 (`Tests/CheapshotCoreTests/PDFSourceTests.swift:417-422`, `:426`, `:450`;
   `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:315`). The safety of a 45, 89 or 91 rests on
   PDFKit rounding it before `Sources/CheapshotCore/PDF/PDFSource.swift:234` (risk 1), and no test
   would notice if a PDFKit change stopped rounding.

2. **No negative or over-360 rotation test.** The tests only set 0/90/180/270
   (`Tests/CheapshotCoreTests/PDFSourceTests.swift:417-422`). PDFKit already normalises -90 to 270
   and 450 to 90 (measured), so the wrap at `Sources/CheapshotCore/PDF/PDFSource.swift:234` is a
   second line of defence that no test reaches.

3. **No high-DPI refusal on a normal box.** The DPI test covers 0, -72, infinity and NaN
   (`Tests/CheapshotCoreTests/PDFSourceTests.swift:484`), but not a large finite DPI. The side
   cap reached through `dpi` (`Sources/CheapshotCore/PDF/PDFSource.swift:241`) is never exercised;
   the cap tests use huge document boxes at 144 DPI instead (`:491-518`).

4. **No very-low-DPI test.** A positive DPI whose side rounds to 0
   (`Sources/CheapshotCore/PDF/PDFSource.swift:240-245`) is not tested; the refusal list at
   `Tests/CheapshotCoreTests/PDFSourceTests.swift:484` has no tiny positive value.

5. **No fractional DPI or rounding-boundary test.** Sizes are checked only at 72 and 144 with
   integral crop boxes (`Tests/CheapshotCoreTests/PDFSourceTests.swift:356-369`), so the rounding
   at `Sources/CheapshotCore/PDF/PDFSource.swift:240` is untested for non-integral products.

6. **No pixel-content check at any DPI other than 144.** The pixel probes run at 144
   (`Tests/CheapshotCoreTests/PDFSourceTests.swift:382`, `:406`, `:436`, `:464`;
   `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:320`); the 72 DPI case checks only sizes
   (`Tests/CheapshotCoreTests/PDFSourceTests.swift:363-368`).

7. **No empty or non-finite crop box test.** The `crop.width > 0` guard
   (`Sources/CheapshotCore/PDF/PDFSource.swift:232`) is not exercised by a fixture; the refusal
   test uses a valid crop box and varies only the DPI
   (`Tests/CheapshotCoreTests/PDFSourceTests.swift:479-486`). A NaN or infinite crop side is
   untested too, though the same guard covers it.

8. **The absurd-box test can silently skip its own cases.** The per-case guard skips a box PDFKit
   clamped (`Tests/CheapshotCoreTests/PDFSourceTests.swift:497-500`) and the area-cap case is
   wrapped in an `if` with no assertion that it ran (`:508-513`); only `tried.isEmpty` (`:504`)
   proves the side-cap branch ran. The debug `print` at `:505` also writes to the test log.

9. **No test that the raster is fully painted or that content reaches its edges.** The corner
   probes sample 20 px inside the markers (`Tests/CheapshotCoreTests/PDFSourceTests.swift:417-422`,
   `:450-476`), so a shift or clip of up to 20 px could still pass. `inkBounds` gives a real
   bounding box, but only at 144 DPI and only against the padded box
   (`Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:273-287`, `:312-334`).

10. **No annotation or form-field raster test.** `PDFLayerBoxes.swift:11` says annotations and
    form fields are drawn by `renderCropBox`, but every fixture draws page content only (fills
    or CoreText lines), with no annotation or form field
    (`Tests/CheapshotCoreTests/PDFSourceTests.swift:304-324`,
    `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:50-84`).

11. **No negative-offset or outside-media crop fixture.** All crop boxes are inside the media box
    (`Tests/CheapshotCoreTests/PDFSourceTests.swift:394-400`, `:450-457`;
    `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:196-210`), so the low risk in Correctness
    risk 5 is unverified.

12. **No test at exactly the side cap for `renderCropBox`.** `pixelSize` has the 16,384 pt at
    `renderScale` case (`Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift:56-63`), but no crop
    box of exactly 16,384 pt is rendered, so the `<=` at
    `Sources/CheapshotCore/PDF/PDFSource.swift:241` is pinned only on the other function.

13. **The unallocatable-bitmap nil path is untested.** The `CGContext` failure return at
    `Sources/CheapshotCore/PDF/PDFSource.swift:245-248` cannot be forced easily, so it is accepted
    as a gap rather than a defect.

## Follow-ups

1. Add a `/Rotate 45` and a `-90` fixture that pin PDFKit's rounding and the matching raster
   size, so `Sources/CheapshotCore/PDF/PDFSource.swift:234` stays correct if PDFKit changes. This
   closes Test gaps 1 and 2.

2. Document, or change, the area-cap asymmetry between `renderCropBox`
   (`Sources/CheapshotCore/PDF/PDFSource.swift:217-220`, `:241-242`) and `pixelSize`
   (`:99-101`). Either say plainly that a legal 200-inch page has no crop raster at 144 DPI, or
   downscale rather than return nil. This is Correctness risk 2.

3. Add a high-DPI refusal case and a tiny-positive-DPI case to
   `Tests/CheapshotCoreTests/PDFSourceTests.swift:479`, and a fractional-DPI size case near
   `:356`. This covers Test gaps 3, 4 and 5.

4. Add an empty-crop and a NaN-crop fixture for the guard at
   `Sources/CheapshotCore/PDF/PDFSource.swift:232`. This covers Test gap 7.

5. Add a full-raster paint assertion (every pixel outside the marker is white, the marker reaches
   the expected edge) and an annotation fixture. This covers Test gaps 9 and 10.

6. Make the area-cap case at `Tests/CheapshotCoreTests/PDFSourceTests.swift:508-513` assert that
   it ran, and drop the `print` at `:505`. This covers Test gap 8.

7. Wire `renderCropBox` into the flattened-PDF redaction path, or mark it test-only until that
   lands. At HEAD no production code calls it (`Sources/CheapshotCore/PDF/PDFSource.swift:230`),
   so its contract is exercised only by tests and can drift before the caller arrives.

## Verdict

**sound with follow-ups.** No defect was found: offset crop boxes and /Rotate 0/90/180/270 are
pinned by pixel probes and by an ink-bounds oracle, a non-quarter-turn /Rotate arrives already
rounded by PDFKit (measured), and absurd document boxes fail closed. The follow-ups are a pin for
PDFKit's rotation rounding (`Sources/CheapshotCore/PDF/PDFSource.swift:234`), the legal-large-page
refusal caused by the area cap (`:217-220`, `:241-242`), several untested refusal branches, and the
function's lack of a production caller (`:230`). None of them blocks the merge as it stands.
