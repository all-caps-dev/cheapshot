# Advisory review: PR #86, PDFSource.pixelSize pins (CHE-197)

Reviewed commit: `a1bb190c8bcda3be2b7ad0c6c80314ee9df31e44`, "tests: pin PDFSource.pixelSize at the side cap, quarter turns and degenerate boxes (CHE-197) (#86)", 2026-11-30.
Scope: advisory only. This is not a pre-push-review and it ships nothing. The commit adds `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift` (145 lines) and `docs/analysis/CHE-143-pixelsize-pins.md` (79 lines). No existing source or test file changed. Every `Sources/` and `Tests/` line citation below is pinned to the reviewed commit `a1bb190` (check with `git show a1bb190:<path>`), not to this branch's base `81e0e64`, where `PDFSource.swift` and `PDFSourceTests.swift` have since moved. At `81e0e64` the cited spots sit at: `pixelSize` `PDFSource.swift:129-139` (normalisation 131, rounding 134, guard comment 135, guard 136-137), `process` fail-closed 144-146, `maxCropRenderSide` 247, `renderScale` 57; in `PDFSourceTests.swift` the "crafted page" comment is 597, the test body 601-621 and the infinity and NaN-width fixtures 607 and 608. `PDFPixelSizePinTests.swift` is unchanged between the two commits, and `docs/analysis/CHE-143-pixelsize-pins.md` changed in one line (line 3) with no line shift, so citations into those two files hold at both. It is a static read: no build or test was run for it. The file holds eight tests, matching the companion doc's "all eight pins pass" (`docs/analysis/CHE-143-pixelsize-pins.md:13`).

## Summary

The PR pins `PDFSource.pixelSize` (`PDFSource.swift:105-114`) at three families of edge: the side cap, quarter turns, and degenerate media boxes. The pins are honest about what PDFKit actually keeps: each over-cap refusal asserts the kept side before the nil check (`PDFPixelSizePinTests.swift:71, 80, 91`), the quarter-turn tests assert `/Rotate` survived the write (`PDFPixelSizePinTests.swift:92, 102`), and the negative-width and NaN-height pins assert the kept box (`PDFPixelSizePinTests.swift:128, 141-142`). The doc records the shapes PDFKit normalises and discloses that `render` is not pinned (`docs/analysis/CHE-143-pixelsize-pins.md:18-22`).

The width side of the cap is pinned at both boundaries: 16,384 pt accepted (`PDFPixelSizePinTests.swift:56-62`) and 16,384.5 pt refused (`PDFPixelSizePinTests.swift:66-72`), so a `<` for `<=` change fails. The quarter-turn swap is pinned in the accepted tuple only (`PDFPixelSizePinTests.swift:98-105`). The refusal half of the quarter turn is not sensitive to the swap, and the test says so (`PDFPixelSizePinTests.swift:84-86`).

The gaps are boundary coverage, not defects in what is written. The height side of the cap is never the deciding term in any fixture, so `ph <= maxCropRenderSide` (`PDFSource.swift:112-113`) could be deleted and every pin still passes. Only `/Rotate 90` is exercised, so the normalisation at `PDFSource.swift:107` is pinned at one of its four quarter-turn inputs. The rounding step at `PDFSource.swift:110` puts the real accept/refuse boundary at 32,768.5 px, and no fixture sits there. `ph > 0` is never the deciding term either. The doc's own follow-up on the negative side (`docs/analysis/CHE-143-pixelsize-pins.md:25-29`) is the one place where the pin locks in behaviour the source comment calls wrong.

## Correctness risks

1. **The negative-width pin asserts acceptance that the guard's comment calls a refusal.** The pin asserts `pixelSize` returns (200, 200) for a box PDFKit keeps as `size.width` -100 (`PDFPixelSizePinTests.swift:126-131`), while the comment above the guard says "An empty, negative or non-finite side ... no usable size" (`PDFSource.swift:111`). The pin is correct about main's behaviour: `CGRect.width` reads the magnitude, so `pw > 0` passes. But it fixes the disagreement in a test rather than in the source, and a future fix must flip the pin (`PDFPixelSizePinTests.swift:119-122`, `docs/analysis/CHE-143-pixelsize-pins.md:28-29`). Whether the ink lands on the 200 x 200 bitmap is untested, so the pin cannot say whether the accepted page reads blank. Severity: follow-up, disclosed by the doc.

2. **The zero-width pin does not assert the kept box, so the doc's claim about it is unenforced.** The test asserts only the refusal (`PDFPixelSizePinTests.swift:114`); the kept box appears only in the failure message. The doc states PDFKit collapses the fixture to `(0, 0, 0, 0)` (`docs/analysis/CHE-143-pixelsize-pins.md:55, 64-66`), but nothing fails if that stops being true. If PDFKit ever keeps 0 x 100, the pin still passes and the doc goes stale. The shape the pin actually proves is "an empty box is refused", not "a zero-width box with a live height is refused".

3. **The non-finite pins guard shapes only reachable through the API, not through a parsed document.** Both NaN fixtures set the box with `PDFPage.setBounds` (`PDFPixelSizePinTests.swift:139`, `Tests/CheapshotCoreTests/PDFSourceTests.swift:532`), and the infinity fixture does the same (`PDFSourceTests.swift:531`). A PDF real number is finite, so a page read from a file cannot carry NaN or infinity in its media box. The `isFinite` checks at `PDFSource.swift:112` are therefore pinned against PDFKit's in-memory model, not against a real document. Low severity, but the existing test's framing ("a crafted page", `PDFSourceTests.swift:521`) suggests otherwise.

4. **The fixtures hard-code the cap and the scale.** 16,384 pt at `renderScale` 2 is 32,768 px, written as literals (`PDFPixelSizePinTests.swift:57, 61`), and 14,400 pt as the spec maximum (`PDFPixelSizePinTests.swift:99`). That is what a pin should do, but a change to `maxCropRenderSide` (`PDFSource.swift:213`) or `renderScale` (`PDFSource.swift:45`) fails these tests without saying which constant moved. The existing suite derives nothing either (`PDFSourceTests.swift:530-544`), so this is consistent, not a new defect. The companion doc cites `PDFSource.swift:213` for the cap (`docs/analysis/CHE-143-pixelsize-pins.md:34`); that was right at `a1bb190` and is 247 at `81e0e64`. Likewise the guard comment it and the test cite as `PDFSource.swift:111` (`docs/analysis/CHE-143-pixelsize-pins.md:25`, `PDFPixelSizePinTests.swift:120`) is at 135 at `81e0e64`.

5. **The quarter-turn refusal test cannot fail if the swap is removed.** Its fixture is 100 x 16,385 pt (`PDFPixelSizePinTests.swift:88`), so one side is over the cap whichever axis it lands on; the test comment says exactly this (`PDFPixelSizePinTests.swift:84-86`). The refusal half of the quarter-turn boundary is therefore not a swap pin. The swap is pinned only by the accepted tuple (`PDFPixelSizePinTests.swift:104-105`), and that tuple is the one thing in the PR that would catch a broken swap.

## Test gaps

1. **The height side of the cap is unpinned.** `ph <= maxCropRenderSide` (`PDFSource.swift:113`) is never the deciding term. Every unturned fixture's height is at most 100 pt (`PDFPixelSizePinTests.swift:57, 67, 77, 111, 126, 139`). Of the two quarter-turned pages, the tall one's 16,385 pt side becomes `pw` after the swap and is refused by the `pw` cap (`PDFPixelSizePinTests.swift:88`), and the wide one's 14,400 pt side becomes `ph` = 28,800 px, under the cap (`PDFPixelSizePinTests.swift:99, 105`). Deleting the `ph` cap would leave all eight pins green. A portrait fixture of 100 x 16,384 pt accepted and 100 x 16,384.5 pt refused is missing.

2. **The rounding boundary is unpinned.** The cap is compared after `.rounded()` (`PDFSource.swift:110`), so a side of 16,384.25 pt (32,768.5 px) is refused and 16,384.24 pt (32,768.48 px) is accepted. The pins bracket this at 32,768.0 accepted (`PDFPixelSizePinTests.swift:61`) and 32,769.0 refused (`PDFPixelSizePinTests.swift:72`), but nothing sits at the boundary itself. A guard that compared unrounded floats would pass every pin.

3. **Only `/Rotate 90` is pinned.** The normalisation at `PDFSource.swift:107` treats 270, -90 and -270 as quarter turns as well. No fixture uses any of them (`PDFPixelSizePinTests.swift:88, 99`). A guard that recognised only 90 would pass all eight pins.

4. **A half turn is not pinned as a non-swap.** `PDFSource.swift:107` requires `% 180 == 90`, so `/Rotate 180` must not swap. No fixture asserts that, so a guard that swapped on 180 would pass every pin.

5. **Zero height is unpinned.** The zero-width fixture collapses to an empty box (`PDFPixelSizePinTests.swift:110-114`, `docs/analysis/CHE-143-pixelsize-pins.md:55`), where both sides are zero, so only `pw > 0` can fire. No fixture has a live width and a zero height, so `ph > 0` (`PDFSource.swift:112`) is never the deciding term.

6. **Negative height is unpinned.** Only a negative width is set (`PDFPixelSizePinTests.swift:126`). The mirror case, a box with `size.height` -100 and a live width, is untested.

7. **Infinity on one axis only is unpinned.** The prior test uses infinity on both axes (`PDFSourceTests.swift:531`); NaN on the width is covered there (`PDFSourceTests.swift:532`) and NaN on the height here (`PDFPixelSizePinTests.swift:139`). An infinite width with a finite height, or the reverse, has no fixture.

8. **`render` is not pinned for any degenerate or swapped shape.** The PR pins `pixelSize` only (`docs/analysis/CHE-143-pixelsize-pins.md:18-22`), so whether the ink lands on the bitmap for the negative-width box (`PDFPixelSizePinTests.swift:126`) or a negative-origin box is untested. That is the gap that decides whether an accepted degenerate page reads blank, which is the concern the guard's comment raises (`PDFSource.swift:111`).

9. **Acceptance at the cap is not pinned through `process`.** `pixelSize` returning a size is pinned (`PDFPixelSizePinTests.swift:61`), but the fail-closed path that consumes it (`PDFSource.swift:118-120`) is not, so "every spec-conforming page is still read" rests on the size function alone.

## Follow-ups

1. **Fix the guard/comment mismatch, and flip the pin in the same change.** Either drop "negative" from the comment above the guard (`PDFSource.swift:111` at `a1bb190`, 135 at `81e0e64`), or make the guard refuse a negative `size` side. If the guard changes, `PDFPixelSizePinTests.swift:129-131` must become `XCTAssertNil`, as its comment says (`PDFPixelSizePinTests.swift:119-122`). Before choosing, measure whether `render` keeps the ink for a negative-size or negative-origin box; that decides whether the current acceptance loses text or not.

2. **Add the missing boundary pins from the list above**: the height cap at 16,384 pt and 16,384.5 pt, the rounding boundary at 16,384.25 pt, `/Rotate 270` and `/Rotate -90`, `/Rotate 180` as a non-swap, a zero-height box with a live width, a negative height, and infinity on one axis only. They are cheap and each one closes a term of the guard at `PDFSource.swift:112-113` that no pin reaches today.

3. **Assert the kept box in the zero-width pin** (`PDFPixelSizePinTests.swift:113-114`), so the doc's `(0, 0, 0, 0)` claim (`docs/analysis/CHE-143-pixelsize-pins.md:55`) fails loudly if PDFKit changes.

4. **Pin `render` for the negative-size and negative-origin shapes**, or state in the doc that the ink question is open. Today the doc says it is open (`docs/analysis/CHE-143-pixelsize-pins.md:18-22`), which is honest, but the pin it protects is the one that could lose text.

5. **Share `makePDF` with `PDFSourceTests`, or move it to a shared helper.** It is a copy of an instance method (`PDFPixelSizePinTests.swift:30-48`), and two copies of a PDF builder will drift.

6. **Say in the doc that the NaN and infinity fixtures are API-only shapes** (`PDFPixelSizePinTests.swift:139`, `PDFSourceTests.swift:531-532`). The existing test's comment calls them crafted pages (`PDFSourceTests.swift:521`), which a parsed PDF cannot produce for a media box. Line references to `PDFSource.swift` in the companion doc (`:213`, `:111`) and in the test comment (`PDFPixelSizePinTests.swift:120`, `:111`) are now stale; check them against the tree at the time of the change (at `81e0e64` they are 247 and 135), or cite the symbol (`maxCropRenderSide`, the comment above the `pixelSize` guard) so they stop drifting.

## Verdict

sound with follow-ups.

The pins are accurate about what main does, the width side of the cap is pinned at both boundaries, and the swap is pinned where it is observable. The follow-ups are boundary coverage (the height cap, rotations other than 90, the rounding boundary, zero height) and the negative-side mismatch between the guard and its comment. None of them is a defect in the behaviour this PR ships, because it ships no behaviour change.
