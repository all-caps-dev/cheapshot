# Test gaps: the redact engine (Redact, RedactPDF, RedactOCR) (CHE-765)

Advisory, read-only analysis. No source file was changed.
Scope: `Sources/CheapshotCore/Redact/Redact.swift` (678 lines), `RedactPDF.swift` (375 lines) and `RedactOCR.swift` (24 lines), read line by line against `RedactEngineTests`, `RedactImageTests`, `RedactPDFTests`, `RedactPDFLiveTests`, `RedactLargePageTests`, `RedactOrientationTests`, `RedactOCRDefaultTests`, the three `RedactLines*` files, and every other test that calls into these files (`PDFRedactMeasurementTests`, `RedactOutcomeTests` in Portable, and the CLI's `RedactCommandTests`, `RedactCommandPDFTests` and `RedactRefusalTextTests`).
Tree: origin/main 53c6b83. Every line number below is at that commit.

This change also adds two test files that close the cheap gaps through the seams the engine already has: `Tests/CheapshotCoreTests/RedactEngineGapTests.swift` and `Tests/CheapshotCoreTests/RedactPDFGapTests.swift`. Neither calls Vision (OCR is a stub `RedactOCR`), so they sit outside the Vision lock like `RedactEngineTests`.

## Where this sits beside the other gap docs

This list does not repeat what the earlier docs say; it points at them.

- `test-gaps-image-io.md` covers `ImageLoader` and `ImageEncoder` only. Its item E1 (clamped NaN quality) is the encoder side of `RedactEngineTests.swift:396`; the engine itself had no gap list until this one.
- `test-gaps-pdf.md` covers `PDFSource`, `FlatPDFWriter` and `FlatPDFCheck`. Its rows G20 and G21 cite `RedactPDF.swift:189` (dpi), `:222` (no crop box) and `:229` (`layerBoxer`); all three still hold at 53c6b83 and are not listed again here.
- `test-gaps-redaction-core.md:3` puts `Redact/` out of its scope; this doc is the one that covers it.
- `test-gaps-masker.md:34-36` and `:110` cite `RedactOCR.swift:22` and `Redact.swift:240` as the floor-read arm of the masker; the masker side of that stays there.
- `test-gaps-portable-redact-small.md:66` notes `Redact.swift:498` passes the unwritable policy, and `:69-70` that `isBlank` is reached through `Redact.swift:657` and `RedactPDF.swift:324`. Both are consistent with the rows below.
- `core-test-map.md:118-124` said `RedactOCR` had no direct test. `RedactOCRDefaultTests` (CHE-781) has since pinned its `fast` default, so that row is closed.
- `test-gaps-cli-runner.md:20` said the `unstableMask`, `verifyFailed` and `metadataCheckFailed` refusal sentences were not pinned in the CLI. `RedactRefusalTextTests` (CHE-688) has since pinned them.
- The Kind vocabulary (`none`, `assert`, `defensive`) is the one defined at `test-gaps-cli-runner.md:63-65`.

Two of the named test files do not reach these three sources at all: `RedactOrientationTests` goes through `ImageLoader`, `Masker.paint` and `Masker.pngData`, and the `RedactLines*` files test `Pipeline.redactLines`. They are listed here so nobody reads them as engine coverage.

## Summary

The engine's decisions are well covered. Every `RedactOutcome` row, every verify verdict, every loop end, the re-read rule, the alpha alternates, the fast-read merge, the input failures a caller can cause with ordinary bytes, and the PDF page refusals already had a stub-OCR test, and live Vision tests cover the same paths on real pixels. The gaps were in three places: the failure sentences the CLI prints (no test pinned most of them), the PDF option gates and the `pdf(url:)` front door, and small pure helpers (`sourceExtension`, `hasTransparency`, `flat(like:)`, the off-image and clipping arms of `fastBoxes` and `rereadLostLines`, `readBack`, `hitsOnly`). Those are now closed. What is left is defensive: guards behind a CoreGraphics allocation or a header that disagrees with its own decode, which a test can only reach with a seam the source does not have.

| Area | Branches reviewed | With a test (before) | Closed by this change | Without a test (after) |
|---|---|---|---|---|
| `Redact.swift` | 57 | 34 | 11 | 11 |
| `RedactPDF.swift` | 42 | 20 | 12 | 10 |
| `RedactOCR.swift` | 4 | 4 | 0 | 0 |

Of the 21 open rows, 20 are `defensive` and 1 is `none` (file growth during the read). Row 1, the infinite floor, was closed on main by #295 (CHE-818) after this analysis.

## Covered before this change

Line ranges in the Test column are test function names in the named file.

| Source | Branch | Test |
|---|---|---|
| Redact.swift:220 | empty rules, and rules that did not compile, refused as `unusableRules` | RedactEngineTests.testRedactorWithoutWorkingRulesIsRefused |
| Redact.swift:238-240, :646-652 | OCR errors become `.ocr`, with OCR's message or `OCR failed` | RedactEngineTests.testOCRErrorThrows |
| Redact.swift:255-266 | alpha alternates: over black and over coverage for a transparent source, one scan for an opaque one | RedactEngineTests.testTransparentSourceIsAlsoScannedOverBlackAndOverItsCoverage, testFaintAlphaMarkIsFoundInTheCoveragePicture, testOpaqueSourceRunsOneFirstScan |
| Redact.swift:267-271 | the empty-read gate stays shut for fast lines, opens on a scan box | RedactEngineTests.testFastLinesDoNotOpenTheEmptyReadGate, testFastLinesDoNotOpenTheEmptyReadGateOnARetriedPhoto, testFastLinesAreMergedOnceAScanBoxOpensTheEmptyReadGate |
| Redact.swift:277-292 | blank check, the early unread return, and the flat base | RedactEngineTests.testEmptyThenEmptyOnScreenshotLikeIsUnreadAndReturnsNoBytes, testThinCheckedReadOrFailedFastProbeIsUnread, testBlankImageStillRunsVerifyAndMetadataCheck, testBlankCopyIsOneFlatColour, testNearlyBlankScreenshotIsUnread |
| Redact.swift:303-309 | encoder: `metadataCheck` refuses, any other error throws `.encode` | RedactEngineTests.testEveryWrittenReasonRunsEveryGate, testNoTextPhotoWithDirtyMetadataIsRefused, testEncoderErrorThrowsEncode |
| Redact.swift:312, :671-677 | every verify verdict and its step | RedactEngineTests.testEveryVerifyResultIsMapped, testEveryVerifyRefusalReachesTheResult, testEngineRefusesWhenEncodedBytesShowAnUnpaintedBox |
| Redact.swift:313-321 | re-read rule on approve | RedactEngineTests.testBlankReReadAfterPreflightSawLinesIsUnreadAndReturnsNoBytes, testReReadThatReadsFewerThanHalfTheVisibleLinesIsUnread |
| Redact.swift:328-348 | loop ends, rounds cap, and the non-approved refusal | RedactEngineTests.testColdFirstRoundIsCaughtByTheReRead, testMaskThatNeverSettlesIsUnstable, testCleanOnlyOnAFourthReReadIsStillUnstable, testEveryLoopEndMapsToItsRefusal |
| Redact.swift:349-361 | `decide` by policy, and re-read lines that block blank and no-text | RedactEngineTests.testNoTextFollowsThePolicy, testMaskPolicyRefusesBlankRedactPolicyWritesIt, testReReadLinesBlockBlankAndNoText; RedactOutcomeTests (Portable) |
| Redact.swift:362-374 | written bytes are the verified bytes; `refusal(for:)` | RedactEngineTests.testWrittenBytesAreTheBytesVerifyRead, testEveryLoopEndMapsToItsRefusal |
| Redact.swift:394-407 | `rereadLostLines` rule (no clipping case) | RedactEngineTests.testReReadLostLinesRule |
| Redact.swift:413-428 | `fastBoxes`: unaccounted lines painted, accounted and symbol-only lines not, rule hits painted | RedactEngineTests.testUnaccountedFastLineIsPainted, testAccountedAndSymbolOnlyFastLinesAreNotPainted, testRuleMatchInTheFastReadIsPainted |
| Redact.swift:489-500 | byte limit, empty, garbage, truncated, unsupported type, WebP under refuse | RedactEngineTests.testFailuresThrowAndNeverReturnData |
| Redact.swift:492, :502-505 | first frame only, frame count, output container per source and `.fixed` | RedactEngineTests.testFirstFrameOnlyAndFrameCount, testOutputContainerFollowsTheSourceAndQ4 |
| Redact.swift:512-513 | pixel limit from the header | RedactEngineTests.testFailuresThrowAndNeverReturnData ("too many pixels") |
| Redact.swift:531-542, :572-588 | `composite` and `coverage` main paths | RedactEngineTests.testTransparencyIsFlattenedOntoWhite, testFaintAlphaMarkIsFoundInTheCoveragePicture |
| Redact.swift:614-619 | `readFile`: missing, directory, over the limit, good file | RedactEngineTests.testURLInput |
| Redact.swift:640-643 | floor clamped up to the default, NaN and negatives to 0.3, high values to `maxFloor` | RedactEngineTests.testFloorIsClampedUpToTheDefault, testLineAtTheFloorIsPaintedAsLowConfidence, testFloorAtOneNeverPaintsAConfidentLine |
| Redact.swift:655-658 | `isUniform` | RedactEngineTests blank tests above |
| Redact.swift (live) | every path above on real Vision reads | RedactImageTests, RedactLargePageTests |
| RedactOCR.swift:8, :11 | `checked` and `scan` stubs | every stub test in RedactEngineTests and RedactPDFTests |
| RedactOCR.swift:15 | `fast` default answers nil | RedactOCRDefaultTests (CHE-781) |
| RedactOCR.swift:20-23 | `.live` | RedactImageTests, RedactLargePageTests, RedactPDFLiveTests (live Vision, under the lock) |
| RedactPDF.swift:188 | empty rules | RedactPDFTests.testRulesThatRedactNothingFail |
| RedactPDF.swift:189 | dpi out of range or not finite | RedactPDFTests.testBadDPIFails |
| RedactPDF.swift:194-196 | byte limit, not a PDF, locked | RedactPDFTests.testOverTheByteLimitFailsBeforeParsing, testNotAPDFFails, testLockedPDFFails |
| RedactPDF.swift:200 | range past the last page | RedactPDFTests.testRangeOutsideTheDocumentFails |
| RedactPDF.swift:201 | page cap, default 200, range under the cap | RedactPDFTests.testOverThePageCapFailsBeforeAnyPage, testDefaultCapIs200, testRangeUnderTheCapWritesOnlyThosePages |
| RedactPDF.swift:218-226 | crop box rendered, quarter turn kept | RedactPDFTests.testCropBoxIsWhatIsRendered, testQuarterTurnedPageKeepsItsTurn |
| RedactPDF.swift:229-232 | unplaced layer hit refuses, off-raster box not counted | RedactPDFTests.testUnplacedLayerHitRefusesThePage, testALayerBoxOffTheRasterIsNotCounted |
| RedactPDF.swift:235-240, :250 | layer key painted black, OCR box beside it | RedactPDFTests.testOutputIsPicturesOnlyAndLayerKeyIsBlack, testOCRBoxIsPaintedBesideTheLayerBox |
| RedactPDF.swift:242-246 | engine failure on a page fails the document | RedactPDFTests.testAPageThatThrowsMeansNoOutput, testOCRFailingOnPageTwoOfThreeLeavesNoFile |
| RedactPDF.swift:256-263 | unread page with no paint refused; mask policy refuses the blank page | RedactPDFTests.testARefusedPageMeansNoOutput, testMaskPolicyRefusesTheBlankPage, testBlankMiddlePagePasses |
| RedactPDF.swift:264-271 | hits-only page written; cold read beside text stays refused | RedactPDFTests.testPageOfOnlyLayerHitsIsWritten, testColdReadBesideOtherTextStaysRefused; RedactPDFLiveTests.testPageWithOnlyAKeyIsWritten |
| RedactPDF.swift:279-282 | layer paint lost in encoding is refused | RedactPDFTests.testLayerPaintLostInEncodingIsRefused |
| RedactPDF.swift:284-286 | page reports | RedactPDFTests.testEachPageIsEncodedAsJPEGAtThePDFQuality |
| RedactPDF.swift:290-296 | writer seam and `FlatPDFCheck` | RedactPDFTests.testWriterAddingInfoIsCaught |
| RedactPDF.swift:297, :368 | read-back finds an annotation | RedactPDFTests.testWriterKeepingAnAnnotationIsCaught |
| RedactPDF.swift (determinism, canaries) | same bytes twice; nothing from the source carries over | RedactPDFTests.testSameInputGivesTheSameBytes, testNothingFromTheSourceCarriesOver, testAttachmentScriptFormAndInfoCanariesAreAbsent |
| RedactPDF.swift:168-182 | `pdf(url:)` success path | CLI RedactCommandPDFTests (live) |
| RedactPDF.swift:74-104 | `locked_pdf`, `over_page_cap`, `unreadable` and page-range sentences | CLI RedactCommandPDFTests.testPDFFailureWords, RedactCommandTests ("not a PDF this engine can read") |

## Closed by this change

Each row was a gap at 53c6b83 and now has a test in one of the two new files.

| # | Source | Branch | Kind before | New test |
|---|---|---|---|---|
| C1 | Redact.swift:94-104 | every `Failure` description (the CLI prints it, `RedactCommand.swift:331`) | none | RedactEngineGapTests.testEveryFailureDescriptionIsPinned |
| C2 | Redact.swift:611 | a URL that is not a file is `.unreadable`, no OCR | none | RedactEngineGapTests.testNonFileURLIsUnreadable |
| C3 | Redact.swift:614, :618 | a FIFO opens without blocking (`O_NONBLOCK`) and is refused as not regular | none | RedactEngineGapTests.testFIFOIsUnreadableAndDoesNotBlock |
| C4 | Redact.swift:592-606 | the whole `sourceExtension` table and its nil rows | assert | RedactEngineGapTests.testSourceExtensionTable |
| C5 | Redact.swift:560-567 | `hasTransparency` on no-alpha, opaque-alpha and one clear pixel | assert | RedactEngineGapTests.testHasTransparency |
| C6 | Redact.swift:431-443 | `flat(like:)` is the first pixel's colour everywhere | assert | RedactEngineGapTests.testFlatLikeIsTheFirstPixelColourEverywhere |
| C7 | Redact.swift:420 | a fast line wholly off the image is skipped; one on the edge is boxed whole | none | RedactEngineGapTests.testFastLineOffTheImageIsSkippedAndOneOnTheEdgeIsBoxedWhole |
| C8 | Redact.swift:403 | `rereadLostLines` clips an overhanging line and keeps an off-image one unclipped | none | RedactEngineGapTests.testReReadLostLinesClipsTheOverhangAndKeepsAnOffImageLine |
| C9 | Redact.swift:313-321 | a `.fresh` verdict that lost the preflight's lines is unread, not another round | none | RedactEngineGapTests.testFreshVerdictThatLostThePreflightLinesIsUnread |
| C10 | Redact.swift:349-361 | `decide` sees all three gates and the final box count | assert | RedactEngineGapTests.testDecideSeesAllThreeGatesAndTheFinalBoxCount |
| C11 | Redact.swift:345-348 | refusals before `decide` never call it | assert | RedactEngineGapTests.testRefusalsBeforeDecideNeverReachIt |
| C12 | RedactPDF.swift:190-192 | quality outside 0.5...1, NaN and infinity are `badOption("quality")` | none | RedactPDFGapTests.testQualityOutOfRangeFails |
| C13 | RedactPDF.swift:193 | `maxPages` 0 or negative is `badOption("maxPages")` | none | RedactPDFGapTests.testMaxPagesBelowOneFails |
| C14 | RedactPDF.swift:200 | a range starting at page 0 | none | RedactPDFGapTests.testRangeStartingAtZeroFails |
| C15 | RedactPDF.swift:188 | a rule that did not compile is `unusableRules` | none | RedactPDFGapTests.testRuleThatDidNotCompileFails |
| C16 | RedactPDF.swift:168-182 | `pdf(url:)`: rules first, then missing, folder, non-file URL and over-limit file | assert | RedactPDFGapTests.testURLEntryMapsEachReadFailure |
| C17 | RedactPDF.swift:286 | progress counts only pages that passed, and stops at a refused page | none | RedactPDFGapTests.testProgressCountsOnlyPassedPages |
| C18 | RedactPDF.swift:290-295 | a writer that throws is `.write` (reason `encode`) | none | RedactPDFGapTests.testWriterThatThrowsIsAWriteFailure |
| C19 | RedactPDF.swift:362-372 | `readBack`: page count, page size, unreadable bytes, a page with text, a turned page | none | RedactPDFGapTests.testReadBackRefusals |
| C20 | RedactPDF.swift:309-336 | `hitsOnly` draws a plain page with its box, nil for no box, an all-box page and a busy page | assert | RedactPDFGapTests.testHitsOnlyDrawsOnlyAPlainPageWithItsBoxes |
| C21 | RedactPDF.swift:264-270 | hits-only page: encoder `metadataCheck` refuses, other encoder error is `.page(n, .encode)` | none | RedactPDFGapTests.testHitsOnlyEncoderRefusalAndFailure |
| C22 | RedactPDF.swift:260 | a non-unread refusal on a page with layer paint keeps its reason and is not redrawn | none | RedactPDFGapTests.testNonUnreadRefusalWithLayerPaintKeepsItsReason |
| C23 | RedactPDF.swift:74-104 | every `PDFFailure` reason and sentence | assert | RedactPDFGapTests.testEveryPDFFailureReasonAndSentence |

## Gaps still open

Ranked: the finding first, then branches a caller could reach with an unusual file, then guards behind a CoreGraphics allocation. Each needs a source change (a new seam) to test, so each is a line here, not a fix.

| # | Source | Branch | Nearest test | Kind | Test idea |
|---|---|---|---|---|---|
| 1 | Redact.swift:640-643 | ~~`clampedFloor(.infinity)` returns 0.3, not `maxFloor` (see Findings)~~ **Closed on main by #295 (CHE-818)** | RedactEngineTests.testInfiniteFloorIsClampedLikeAnyOtherNumber | closed | Done: +infinity now clamps to `maxFloor` |
| 2 | Redact.swift:630 | the file grew past the limit during the read | RedactEngineTests.testURLInput | none | Needs a read seam, or a writer racing the read |
| 3 | Redact.swift:624-627 | `read` error, and the `EINTR` retry | RedactEngineTests.testURLInput | defensive | Needs a read seam |
| 4 | Redact.swift:510-511 | header with no pixel size | RedactEngineTests.testFailuresThrowAndNeverReturnData | defensive | A crafted file ImageIO opens without size properties; none found |
| 5 | Redact.swift:519 | `ImageLoader.decode` nil after a good header | RedactEngineTests.testFailuresThrowAndNeverReturnData ("truncated") | defensive | Needs a decode seam |
| 6 | Redact.swift:520-521 | decoded pixels over the limit when the header was under | RedactEngineTests.testFailuresThrowAndNeverReturnData | defensive | Needs a decode seam |
| 7 | RedactPDF.swift:198 | a document with zero pages | RedactPDFTests.testNotAPDFFails | defensive | CoreGraphics writes one blank page on close (probe: `closePDF()` with no page gives `pageCount` 1) |
| 8 | RedactPDF.swift:214 | `page(at:)` nil inside the counted range | RedactPDFTests.testAPageThatThrowsMeansNoOutput | defensive | Unreachable while `count` comes from the same document |
| 9 | RedactPDF.swift:223-225 | raster size differs from the page size | RedactPDFTests.testCropBoxIsWhatIsRendered | defensive | Needs a render seam |
| 10 | RedactPDF.swift:274-276 | written page not JPEG or not the raster size | RedactPDFTests.testEachPageIsEncodedAsJPEGAtThePDFQuality | defensive | The engine is called with `.fixed(.jpeg)` on the raster; needs an encoder that resizes |
| 11 | RedactPDF.swift:363 | written file locked on read-back | RedactPDFGapTests.testReadBackRefusals | defensive | An encrypted fixture straight into `readBack` |
| 12 | RedactPDF.swift:366 | page missing on read-back | RedactPDFGapTests.testReadBackRefusals | defensive | Unreachable after the page-count check |
| 13 | Redact.swift:300 | `Masker.paint` throws, rethrown as `.encode` | RedactEngineTests.testEncoderErrorThrowsEncode | defensive | Needs a paint seam |
| 14 | RedactPDF.swift:235-240 | `Masker.paint` or `opaquePNG` throws, rethrown as `.render` | RedactPDFTests.testOutputIsPicturesOnlyAndLayerKeyIsBlack | defensive | Needs a paint seam |
| 15 | Redact.swift:432-441 | `flat(like:)` guard throws | RedactEngineGapTests.testFlatLikeIsTheFirstPixelColourEverywhere | defensive | CGContext allocation failure |
| 16 | Redact.swift:531-542 | `composite` guard throws | RedactEngineTests.testTransparencyIsFlattenedOntoWhite | defensive | CGContext allocation failure |
| 17 | Redact.swift:572-588 | `coverage` guard throws | RedactEngineTests.testFaintAlphaMarkIsFoundInTheCoveragePicture | defensive | CGContext allocation failure |
| 18 | Redact.swift:565 | `premultipliedBytes` nil means "has transparency" (fail safe: more scans) | RedactEngineGapTests.testHasTransparency | defensive | Needs an image `premultipliedBytes` refuses |
| 19 | Redact.swift:656 | `premultipliedBytes` nil means "not uniform" (fail safe: not blank) | RedactEngineTests.testBlankCopyIsOneFlatColour | defensive | Same |
| 20 | RedactPDF.swift:313 | `premultipliedBytes` count mismatch in `hitsOnly` gives nil (refuse) | RedactPDFGapTests.testHitsOnlyDrawsOnlyAPlainPageWithItsBoxes | defensive | Same |
| 21 | RedactPDF.swift:326-334 | `hitsOnly` context or image creation fails | RedactPDFGapTests.testHitsOnlyDrawsOnlyAPlainPageWithItsBoxes | defensive | CGContext allocation failure |
| 22 | RedactPDF.swift:340-359 | `opaquePNG` guards | RedactPDFTests.testOutputIsPicturesOnlyAndLayerKeyIsBlack | defensive | CGContext allocation failure |

Every defensive row fails closed: it throws or refuses, and none of them returns bytes. Rows 18 and 19 choose the safer answer (scan more, do not call the page blank), and row 20 makes `hitsOnly` refuse the page.

## Findings

### F1. An infinite confidence floor becomes the default floor, not the top floor (touches redaction, minor)

**Fixed on main by #295 (CHE-818):** `clampedFloor(.infinity)` now returns `maxFloor`, pinned by `RedactEngineTests.testInfiniteFloorIsClampedLikeAnyOtherNumber`. The analysis below is kept as found at 53c6b83.

`Redact.clampedFloor` (`Redact.swift:640-643`) returns `RedactDefaults.minConfidence` (0.3) for any non-finite value, `+infinity` included. Its own doc comment (`:637-639`) says "anything over `maxFloor` becomes `maxFloor`", and a finite value such as 7 does become 0.99.

Repro, Swift, in any `@testable import CheapshotCore` test:

```swift
// Swift: the documented rule says +infinity is "over maxFloor", so it should give maxFloor.
XCTAssertEqual(Redact.clampedFloor(7), Redact.maxFloor)          // passes: 0.99
XCTAssertEqual(Redact.clampedFloor(.infinity), Redact.maxFloor)  // fails: returns 0.3
```

Why it touches redaction: a read line at or under the floor is painted as low confidence (`testLineAtTheFloorIsPaintedAsLowConfidence`), so a higher floor paints more. A caller asking for the strictest floor gets the default one instead, and lines read between 0.3 and 0.99 confidence that the caller meant to have painted are left alone unless a rule matches them. It never goes below the default, so nothing the default would paint is left unpainted; the effect is a looser floor than the caller asked for. Reach: only through the public `Redact.Options.minConfidence`; the CLI bounds `--min-conf` to 0...1 (`Options.swift:157-167`, `:297`), so the command line cannot send infinity. No test was added, because a test needs the intended value decided first.

No other bug was found. Every new test passed on main as written.

## Follow-ups

1. ~~F1~~: done on main by #295 (CHE-818).
2. Rows 2, 3, 5, 6, 9 and 13-14: a read, decode, render or paint seam on the engine would turn seven defensive rows into cheap stub tests. Only worth it if one of those paths changes.
3. Rows 7, 8 and 12 are unreachable as written; a comment at each guard saying so would stop the next gap pass from listing them.
