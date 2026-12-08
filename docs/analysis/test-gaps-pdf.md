# CHE-585: untested branches in PDFSource and PDFLayerBoxes

## Summary

Scope: current tree origin/main e5a2ec19 (the build read origin/main `6f0ac742`; neither source
file nor any PDF test file changed between the two). Card CHE-585, advisory and read-only.
Sources: `Sources/CheapshotCore/PDF/PDFSource.swift` and `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift`,
read in full against the PDF test files read in full: `Tests/CheapshotCoreTests/PDFSourceTests.swift`,
`PDFLayerBoxesTests.swift`, `PDFLayerMissTests.swift`, `PDFWordPairTests.swift`,
`PDFPixelSizePinTests.swift` and `PDFRedactMeasurementTests.swift`, plus the redaction tests that
drive the same code (`RedactPDFTests.swift`, `RedactPDFLiveTests.swift`). The review also searched
the rest of `Tests/` (CLI tests included), `mcp/test` and `plugin/tests` for tests that already
exercise a claimed gap, and added `PixelRectTests.swift`, `RunnerTests.swift` and `OptionsTests.swift`
where they cover a path. No source or test file changed. The builder reports that no test was run
for this card (the gaps come from reading every conditional and error path against the assertions);
not rerun in the review.

24 rows: 1 struck as FALSE in review (G18, already covered by a CLI test), 23 live untested
branches or error paths. 15 are testable with the fixture helpers already in `PDFSourceTests` and
`PDFLayerBoxesTests` (several depend on what PDFKit keeps, so each such test records the kept
value), 8 are defensive (allocation-only, unreachable through the public API while PDFKit
behaves as it does today, or already pinned on their reachable side). The highest-value gaps
are the fail-closed document contracts reachable from the CLI: an absurd media box refused through
`pages` rather than only through `pixelSize` (`PDFSource.swift:144`), and a PDF that reports zero
pages (`PDFSource.swift:94`). `PDFLayerBoxes.boxes` with an invalid DPI or an empty crop box
(`PDFLayerBoxes.swift:40`) has a documented contract (`layerLines == 0` plus a counted `unplaced`
hit) that no test pins, but its only production caller refuses both inputs first
(`RedactPDF.swift:189` checks the DPI range, pinned by `RedactPDFTests.testBadDPIFails`;
`RedactPDF.swift:222` refuses a nil `renderCropBox` before the layer boxer runs at `:229`), so it is
a library-contract gap, not a reachable one.

Nothing here is a redaction hole today: every gap is either a refusal path that already fails
closed, or a defensive branch whose success side is pinned by an existing test. This card writes
no test; the "Suggested tests" section is the work list for a follow-up card.

Fixture note: any new fixture below that carries a fake key must assemble it from parts joined
with the join marker `\u{27E6}\u{27E7}` and remove the marker at runtime, as
`PDFLayerBoxesTests.key` does. No whole secret-shaped string goes into a file.

## Covered paths

| Area | Covered behaviour | Existing tests |
|---|---|---|
| `PDFSource.sha256` | Success digest of a file and of a page document | `PDFSourceTests.testSHA256` |
| `PDFSource.pages` open failure | Missing file throws `cannot open PDF` | `PDFSourceTests.testPageRangeAndValidation` |
| `PDFSource.pages` locked document | Password-protected file throws, naming the file | `PDFSourceTests.testPasswordProtectedPDFThrows` |
| `PDFSource.pages` range upper bound | Range over the page count throws | `PDFSourceTests.testPageRangeAndValidation` |
| `PDFSource.pages` lane choice | Garbled layer, layer that drops a line, faithful layer, forced OCR, blank page | `PDFSourceTests.testGarbledTextLayerFallsBackToOCR`, `testTextLayerThatDropsALineFallsBackToOCR`, `testFaithfulTextLayerStaysOnTheTextLane`, `testForceOCRSkipsAGoodTextLayer`, `testScanLaneForPageWithoutText` |
| `PDFSource` checked OCR status | Cold-empty retry, still-empty status, text-lane status, real Vision status, hand-built page has nil status | `PDFSourceTests.testColdEmptyScanPageIsRetriedAndReported`, `testScanPageStillEmptyAfterRetryReportsEmpty`, `testTextLanePageCarriesTheCheckedPass`, `testRealReadReportsStatusPerPage`, `testHandBuiltPageHasNoStatus` |
| `PDFSource.layerMisses` | Pair floor, strict share boundary, cross-line pairs, ligature folding, garbage layer | The three `layerMisses` tests in `PDFLayerMissTests`, `PDFSourceTests.testLayerMissesCountsOnlyLinesTheLayerLacks` |
| `PDFSource.words` and `wordPairs` | Normalisation, token rules, empty and one-word inputs | `PDFWordPairTests` (all six) |
| `PDFSource.textLines` | Text, numbering, boxes, top-left origin, monospace fence, proportional font, attributed index space | `PDFSourceTests.testTextLaneReadsLinesWithBoxesAndMonospaceFence`, `testProportionalFontIsNotFenced`, `testPageAttributedStringSharesTheIndexSpaceOfPageString`, `PDFLayerMissTests.testIsFixedPitchOnlyForMonospacedFonts` |
| `PDFSource.text` | One page with its separator; two pages joined with `--- page 2 ---` through the CLI (`Pipeline.swift:623` calls `PDFSource.text`) | `PDFSourceTests.testTextLaneReadsLinesWithBoxesAndMonospaceFence`, `RunnerTests.testPDFJSONHasSourceShaAndPageLanes` (`Tests/CheapshotCLITests/RunnerTests.swift:537`, assertion at `:569`) |
| `PDFSource.pixelSize` | Side cap at and over, quarter turn, swapped axes, absurd and non-finite boxes, 14,400 pt maximum, degenerate boxes | `PDFPixelSizePinTests` (all eight), `PDFSourceTests.testPixelSizeRefusesAnAbsurdOrNonFiniteMediaBox`, `testRotatedPageRendersItsInkAndSwapsTheBitmap` |
| `PDFSource.render` media box | Rotated page ink, non-zero-origin box not shifted twice | `PDFSourceTests.testRotatedPageRendersItsInkAndSwapsTheBitmap`, `testOffsetMediaBoxIsNotShiftedTwice` |
| `PDFSource.renderCropBox` | Crop size at two DPIs, upright per rotation, ink outside the crop dropped, all four turns, offset crop, non-positive and non-finite DPI, absurd box and area cap, under-cap page | `PDFSourceTests.testCropBoxRenderSizesTheCropBoxAtTheChosenDPI`, `testCropBoxRenderIsUprightPerRotation`, `testCropBoxRenderLeavesOutInkOutsideTheCropBox`, `testCropBoxRenderPutsTheTopLeftMarkerInTheRightCornerForEveryRotation`, `testCropBoxRenderHandlesRotationWithAnOffsetCropBox`, `testCropBoxRenderRefusesANonPositiveOrNonFiniteDPI`, `testCropBoxRenderRefusesAnAbsurdDocumentBox` |
| `PDFLayerBoxes.boxes` geometry | Exact hit line only, pale grey line, rotations 90 and 270, offset crop, real Redactor rule, painted box covers ink on every rotation, no text layer, out-of-order drawing | `PDFLayerBoxesTests.testBoxesFindsOnlyTheRedactedLine`, `testPaleGreySmallKeyStillYieldsItsBox`, `testRotatedPageBoxIsUprightAndMatchesTheRasterSize`, `testRotation270PlacesTheLineAtTheDisplayedBottomLeft`, `testOffsetCropBoxGivesBoxesRelativeToTheCropBox`, `testRealRedactorRuleProducesTheBox`, `testPaintedBoxCoversTheRenderedInkOnEveryRotation`, `testPageWithoutATextLayerReportsZeroLayerLines`, `testOutOfOrderDrawingThatSplitsATokenIsCounted` |
| `PDFLayerBoxes.flagged` | Two-line wrap, line-count change, the `top > last` fallback at `PDFLayerBoxes.swift:87-88` (reached with an empty layer, where the redacted empty text has one line and the layer none), unusable bounds counted, page hit with no line, second unaccounted hit, split token, differing two-line pairing, cross-line lookbehind | `PDFLayerBoxesTests.testSecretWrappedAcrossTwoLayerLinesBoxesBothLines`, `testRuleThatChangesTheLineCountBoxesTheWholeSpan`, `testFlaggedLineWithoutUsableBoundsIsCountedNotDropped`, `testPageHitThatNoLineAccountsForIsCountedUnplaced`, `testUnaccountedPageHitIsCountedEvenWhenAnotherLineIsBoxed`, `testTokenWholeInPageStringButSplitInTheLayerIsCounted`, `testTwoLineRuleThatPairsDifferentlyInTheLayerIsCounted`, `testCrossLineHitThatKeepsTheLineCountBoxesTheValueLine`, `testPageWithoutATextLayerReportsZeroLayerLines` (the fallback) |
| `PDFLayerBoxes.pixelRect` and `withoutWhitespace` | 0, 90, 180 and 270 mapping, a 45 degree rotation falling to the default branch, offset crop, painted coverage; whitespace stripping | `PixelRectTests` (all nine, `Tests/CheapshotCoreTests/PixelRectTests.swift`), plus the rotation tests above and `testPaintedBoxCoversTheRenderedInkOnEveryRotation` end to end |
| Downstream layer gates | Unplaced hit refuses the page, lost paint refused in encoding, layer key painted black, bad DPI refused before any page | `RedactPDFTests.testUnplacedLayerHitRefusesThePage`, `testLayerPaintLostInEncodingIsRefused`, `testOutputIsPicturesOnlyAndLayerKeyIsBlack`, `testBadDPIFails`, `RedactPDFLiveTests.testCardFixtureEveryKeyBlackAndNoTextLeft` |

## Gaps

One row per untested branch or error path. "Reachability" says whether a test can reach it with
today's fixtures or whether it is defensive. The nearest existing test file is the one that
covers the surrounding behaviour. Line numbers are against origin/main e5a2ec19.

| ID | Source | Untested branch or path | Reachability | Nearest existing test file |
|---|---|---|---|---|
| G1 | `Sources/CheapshotCore/PDF/PDFSource.swift:94` | `guard count > 0` throws `has no pages` for a document PDFKit opens with zero pages | Testable if PDFKit opens a zero-page file (a `PDFDocument()` written out with no pages, or a `CGContext` PDF closed with no page); if `PDFDocument(url:)` returns nil the read lands on the open failure at `:88` instead, so the fixture must first assert it opens with `pageCount == 0` | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G2 | `Sources/CheapshotCore/PDF/PDFSource.swift:96` | `r.lowerBound >= 1` half of the range guard (only the upper bound is tested) | Testable: `range: 0...1`. Library callers only: the CLI refuses `0-1` while parsing (`Sources/CheapshotCLI/Options.swift:68`, pinned by `OptionsTests.testRulesAndPages`, `Tests/CheapshotCLITests/OptionsTests.swift:155`) | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G3 | `Sources/CheapshotCore/PDF/PDFSource.swift:101` | `doc.page(at:)` returning nil throws `cannot read page` | Defensive: unreachable while `pageCount` agrees with the page accessor | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G4 | `Sources/CheapshotCore/PDF/PDFSource.swift:144-145` | `pixelSize` nil inside `process` throws `media box too large or invalid`, failing the whole document read | Testable: `setBounds` a 20,000 pt media box, write the document out, assert the kept width, then call `pages` | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G5 | `Sources/CheapshotCore/PDF/PDFSource.swift:149` | A `render` failure propagating out of `process` and `pages` | Defensive: `process` only passes sizes `pixelSize` accepted (positive and capped, `:136`), so render fails only on an unallocatable bitmap; `render`'s own throw is G15 | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G6 | `Sources/CheapshotCore/PDF/PDFSource.swift:152` | A throwing `ocr` reader propagating out of `pages` (the Redact engine tests a throwing OCR, `PDFSource` does not) | Testable: pass an `ocr` closure that throws | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G7 | `Sources/CheapshotCore/PDF/PDFSource.swift:211` | `fontsAreAddressable` false: attributed string length disagrees with `page.string`, so no line is fenced | Testable: call `textLines` on a Menlo page (so a fence would otherwise be set) with a string longer than the page's attributed string | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G8 | `Sources/CheapshotCore/PDF/PDFSource.swift:217` | Whitespace-only layer line skipped (`continue`) | Testable: call `textLines` with a string holding a spaces-only line | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G9 | `Sources/CheapshotCore/PDF/PDFSource.swift:220` | `page.selection(for:)` nil leaves the bbox at `.zero` | Testable if PDFKit returns nil for a range past the page text: call `textLines` with an extra line not on the page and record what PDFKit returns | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G10 | `Sources/CheapshotCore/PDF/PDFSource.swift:225` | The font guard false because `attribute(.font)` is nil: no fence. Review: the `range.length > 0` and `range.location < attr.length` halves at `:224` cannot fail once `fontsAreAddressable` holds (whitespace-only lines are skipped at `:217`, and every line range sits inside a string whose length equals `attr.length`) | Defensive: needs a layer glyph with no font attribute, which CoreText fixtures do not produce. The build's suggested "off-page line" fixture makes `fontsAreAddressable` false, so it exercises G7, not this branch | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G11 | `Sources/CheapshotCore/PDF/PDFSource.swift:263` | `renderCropBox` refuses an empty crop box (`crop.width > 0`, `crop.height > 0`) | Testable if PDFKit keeps an empty crop box: `setBounds` a zero crop box and record what PDFKit kept | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G12 | `Sources/CheapshotCore/PDF/PDFSource.swift:276` | Raster rounding to zero pixels (`width > 0, height > 0` after `Int(pw)`), e.g. a 0.4 pt crop at 72 DPI | Testable if PDFKit keeps a sub-point crop box; record the kept box | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G13 | `Sources/CheapshotCore/PDF/PDFSource.swift:277` | `CGContext` nil in `renderCropBox` | Defensive: only an allocation failure, because the caps reject huge boxes first | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G14 | `Sources/CheapshotCore/PDF/PDFSource.swift:284` | `ctx.makeImage()` nil in `renderCropBox` | Defensive: allocation-only | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G15 | `Sources/CheapshotCore/PDF/PDFSource.swift:291` | `CGContext` nil in `render`, which throws `cannot allocate` | Testable if CoreGraphics refuses a 0 x 0 bitmap (not confirmed in the review): `render(page, width: 0, height: 0)`. Through `pages` it is defensive (G5) | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G16 | `Sources/CheapshotCore/PDF/PDFSource.swift:300` | `ctx.makeImage()` nil in `render`, which throws `cannot render page` | Defensive: allocation-only | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G17 | `Sources/CheapshotCore/PDF/PDFSource.swift:69` | `sha256` rethrows a `Data(contentsOf:)` read failure | Testable directly: `sha256(of:)` on a missing file. Through `pages` it is defensive, since the file was just opened at `:88` | `Tests/CheapshotCoreTests/PDFSourceTests.swift` |
| G18 | `Sources/CheapshotCore/PDF/PDFSource.swift:111` | ~~`text(of:)` joining more than one page with the `--- page n ---` separator~~ | FALSE, struck in review: `RunnerTests.testPDFJSONHasSourceShaAndPageLanes` (`Tests/CheapshotCLITests/RunnerTests.swift:537`) reads a two-page PDF through `Pipeline.swift:623`, which calls `PDFSource.text`, and asserts `--- page 2 ---` at `:569` | `Tests/CheapshotCLITests/RunnerTests.swift` |
| G19 | `Sources/CheapshotCore/PDF/PDFSource.swift:131` | Negative `/Rotate` normalised by `((rotation % 360) + 360) % 360` in `pixelSize` (and the same arithmetic in `renderCropBox`, `:265`) | Testable if PDFKit keeps a negative rotation; record the kept value | `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift` |
| G20 | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:40` | `boxes` guard fails on `dpi <= 0` or non-finite: the layer is not read and a page hit is counted `unplaced` (the contract in the `Result.layerLines` doc, `:26-29`) | Testable directly: `dpi: 0` and `dpi: .infinity` on a page whose text holds a hit. Not reachable through `Redact.pdf`, which refuses a DPI outside 36 to 600 first (`RedactPDF.swift:189`) | `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift` |
| G21 | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:40` | `boxes` guard fails on an empty crop box: same `layerLines == 0`, hit counted `unplaced` contract | Testable if PDFKit keeps an empty crop box: `setBounds` a zero crop box and record what PDFKit kept. Not reachable through `Redact.pdf`, which refuses the page when `renderCropBox` is nil (`RedactPDF.swift:222`) before the boxer runs (`:229`) | `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift` |
| G22 | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:41` | `page.selection(for:)` nil for a non-empty page string: no lines read, hits counted `unplaced` | Defensive: PDFKit normally selects any non-empty string; the empty-string case is pinned by `testPageWithoutATextLayerReportsZeroLayerLines` | `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift` |
| G23 | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:51` | Whitespace-only layer line skipped (`continue`) | Testable: draw a spaces-only line between two real lines | `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift` |
| G24 | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:53` | The `usable` bounds check false, marking the line `.zero` so a hit on it is counted `unplaced` | Defensive: selection bounds for a drawn line are normally usable; the `.zero` handling itself is pinned by `testFlaggedLineWithoutUsableBoundsIsCountedNotDropped` | `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift` |

## Suggested tests

One suggested test per gap, with the single assertion that proves it. Test names fit the class
that owns the fixture helpers (`PDFSourceTests`, `PDFPixelSizePinTests`, `PDFLayerBoxesTests`).
For the defensive rows the assertion pins the reachable side and the comment records why the
branch itself cannot be forced; where an existing test already pins that side, the row names it
and no new test is needed.

| ID | Suggested test | Assertion |
|---|---|---|
| G1 | `PDFSourceTests.testPDFWithNoPagesThrows` (fixture: a zero-page PDF; first assert it opens with `pageCount == 0`) | `XCTAssertThrowsError(try PDFSource.pages(of: noPagesURL, range: nil, minConfidence: 0.3)) { XCTAssertTrue("\($0)".contains("has no pages")) }` |
| G2 | `PDFSourceTests.testPageRangeStartingAtZeroThrows` | `XCTAssertThrowsError(try PDFSource.pages(of: threePageURL, range: 0...1, minConfidence: 0.3))` |
| G3 | `PDFSourceTests.testEveryPageCountedIsReadable` (documents the invariant the nil guard protects) | `XCTAssertTrue((0..<doc.pageCount).allSatisfy { doc.page(at: $0) != nil })` |
| G4 | `PDFSourceTests.testPagesRefusesAPageWithAnAbsurdMediaBox` | `XCTAssertThrowsError(try PDFSource.pages(of: url, range: nil, minConfidence: 0.3)) { XCTAssertTrue("\($0)".contains("media box too large or invalid")) }` |
| G5 | None new: unreachable through `process` (sizes come from `pixelSize`); `render`'s own throw is covered by the G15 test | See G15 |
| G6 | `PDFSourceTests.testPagesRethrowsAFailingOCRReader` | `XCTAssertThrowsError(try PDFSource.pages(of: url, range: nil, minConfidence: 0.3, ocr: { _, _ in throw Boom() }))` |
| G7 | `PDFSourceTests.testTextLinesDoesNotFenceWhenTheAttributedStringLengthDisagrees` (Menlo page) | `XCTAssertTrue(PDFSource.textLines(page, string: page.string! + "\nExtra line", bounds: page.bounds(for: .mediaBox)).allSatisfy { !$0.fenced })` |
| G8 | `PDFSourceTests.testTextLinesSkipsWhitespaceOnlyLines` | `XCTAssertEqual(PDFSource.textLines(page, string: "def main():\n   \nreturn 1", bounds: page.bounds(for: .mediaBox)).map(\.text), ["def main():", "return 1"])` |
| G9 | `PDFSourceTests.testTextLinesKeepsAZeroBBoxForALineOffThePage` (record what `selection(for:)` returned) | `XCTAssertEqual(PDFSource.textLines(page, string: page.string! + "\nNot on the page", bounds: page.bounds(for: .mediaBox)).last?.bbox, .zero)` |
| G10 | `PDFSourceTests.testEveryTextLaneLineOfAFixtureHasAFontAttribute` (documents the invariant the nil-font guard protects; the branch itself needs a glyph with no font) | `XCTAssertNotNil(page.attributedString?.attribute(.font, at: 0, effectiveRange: nil))` |
| G11 | `PDFSourceTests.testRenderCropBoxRefusesAnEmptyCropBox` | `XCTAssertNil(PDFSource.renderCropBox(page: page, dpi: 144))` after `setBounds(.zero, for: .cropBox)` |
| G12 | `PDFSourceTests.testRenderCropBoxRefusesACropBoxThatRoundsToZeroPixels` | `XCTAssertNil(PDFSource.renderCropBox(page: page, dpi: 72))` for a 0.4 x 0.4 pt crop box |
| G13 | Existing: `PDFSourceTests.testCropBoxRenderRefusesAnAbsurdDocumentBox` already renders a 16,000 x 10 pt box just under the side cap (`PDFSourceTests.swift:591-594`); the nil branch is allocation-only | `XCTAssertNotNil(PDFSource.renderCropBox(page: page, dpi: 144))` (the existing assertion) |
| G14 | Existing: `PDFSourceTests.testCropBoxRenderSizesTheCropBoxAtTheChosenDPI` unwraps a rendered image (`PDFSourceTests.swift:439`); the nil branch is allocation-only | `XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))` (the existing assertion) |
| G15 | `PDFSourceTests.testRenderThrowsWhenTheBitmapCannotBeAllocated` | `XCTAssertThrowsError(try PDFSource.render(page, width: 0, height: 0)) { XCTAssertTrue("\($0)".contains("cannot allocate")) }` |
| G16 | Existing: `PDFSourceTests.testRotatedPageRendersItsInkAndSwapsTheBitmap` renders through `render` and measures ink (`PDFSourceTests.swift:354`); the nil branch is allocation-only | `XCTAssertGreaterThan(measured.fraction, 0.005)` (the existing assertion) |
| G17 | `PDFSourceTests.testSHA256ThrowsForAnUnreadableFile` | `XCTAssertThrowsError(try PDFSource.sha256(of: tmp.appendingPathComponent("missing.bin")))` |
| G18 | None: struck as FALSE, covered by `RunnerTests.testPDFJSONHasSourceShaAndPageLanes` | `XCTAssertTrue(text.contains("--- page 2 ---"))` (the existing assertion, `RunnerTests.swift:569`) |
| G19 | `PDFPixelSizePinTests.testNegativeRotationIsNormalised` (record the kept rotation in the failure message) | `XCTAssertEqual(PDFSource.pixelSize(page)?.width, 1584)` after `page.rotation = -90` on a 612 x 792 page |
| G20 | `PDFLayerBoxesTests.testBoxesWithANonPositiveDPIReportsTheHitUnplaced` | `XCTAssertEqual(PDFLayerBoxes.boxes(page: page, dpi: 0, redactor: Self.keyRedactor).unplaced, 1)` (and `layerLines == 0` in the same result) |
| G21 | `PDFLayerBoxesTests.testBoxesWithAnEmptyCropBoxReportsTheHitUnplaced` | `XCTAssertEqual(PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor).unplaced, 1)` after `setBounds(.zero, for: .cropBox)` (and `layerLines == 0`) |
| G22 | Existing: `PDFLayerBoxesTests.testPageWithoutATextLayerReportsZeroLayerLines` pins the empty-string side; a non-empty string PDFKit cannot select cannot be built | `XCTAssertEqual(result.layerLines, 0)` (the existing assertion) |
| G23 | `PDFLayerBoxesTests.testWhitespaceOnlyLayerLinesAreSkipped` | `XCTAssertEqual(PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor).layerLines, 1)` for a page holding one key line and one spaces-only line |
| G24 | Existing: `PDFLayerBoxesTests.testFlaggedLineWithoutUsableBoundsIsCountedNotDropped` pins the `.zero` handling; unusable selection bounds are hard to force through PDFKit | `XCTAssertEqual(result.unplaced, 1)` (the existing assertion) |
