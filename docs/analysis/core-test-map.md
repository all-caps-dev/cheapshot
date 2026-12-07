# CheapshotCoreTests to Sources map (CHE-587)

Read-only inventory of `Tests/CheapshotCoreTests` against `Sources/CheapshotCore`, built at
origin/main 6f0ac742 and reviewed against the current tree origin/main e5a2ec19 (which adds
`ReadBudgetEnvironmentTests.swift` and moves lines in `OCR/OCR.swift` and `Redactor.swift`; the
counts and citations below are for e5a2ec19). No source or test file was changed. Test counts are the number of
`func test` declarations in each file, measured with a pattern count, so they include tests that
skip unless an environment variable is set.

## Summary

| Measure | Count |
|---|---|
| Files under Tests/CheapshotCoreTests | 65 |
| Test-bearing files | 59 |
| Test functions in those files | 783 |
| Support files (fixtures and frozen oracles) | 6 |
| Source files under Sources/CheapshotCore | 23 |
| Source files with a direct test file | 19 |
| Source files with no direct test file | 4 |

Coverage is concentrated: 11 test files (169 tests) target `Mask/Masker.swift`, 9 (88 tests) target
`OCR/OCR.swift` with another 3 (12 tests) on `OCR/ImageLoader.swift`, and 6 (140 tests) target
`Pipeline/Pipeline.swift`. The redact lane under `Redact/` carries 12 files and 216 tests, including
the encoder, metadata, JPEG exit, publish and verify paths. The four source files with no direct
test file are listed in the third section; each is reached indirectly.

Five measurement files are skipped unless an environment variable is set, so a plain filtered run
reports them as skipped: `LoaderDiffMeasurementTests`, `MaskFenceCostMeasurementTests`,
`MaskTimingTests`, `OCRBandingMeasurementTests` and `PDFRedactMeasurementTests`.

## Test to source map

### Test files

| Test file:line | Source file:line | Tests | What it exercises |
|---|---|---|---|
| `Tests/CheapshotCoreTests/BandsTextPathTests.swift:10` | `Sources/CheapshotCore/OCR/OCR.swift:123` | 1 | Banded read plus the redaction and `Pipeline.bandsShow` steps that `Pipeline.readImage` runs, replayed one by one with Vision stubbed; it never calls `readImage` itself (`BandsTextPathTests.swift:36-50`) |
| `Tests/CheapshotCoreTests/ClipboardDefaultsTests.swift:9` | `Sources/CheapshotCore/Clipboard/Clipboard.swift:44` | 4 | `ClipboardSource` protocol extension defaults |
| `Tests/CheapshotCoreTests/FFmpegExtractStubTests.swift:8` | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:114` | 6 | `extract` argv, pts parsing and stderr tail against a stub ffmpeg |
| `Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:9` | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:99` | 9 | `frames` on a real generated clip |
| `Tests/CheapshotCoreTests/FFmpegSeekStubTests.swift:10` | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:178` | 7 | `seek`, `init(times:)`, `findFFmpeg` and `loadJPEG` against a stub |
| `Tests/CheapshotCoreTests/FFmpegTempBaseTests.swift:11` | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:71` | 3 | `defaultTempBase` and TMPDIR handling |
| `Tests/CheapshotCoreTests/FFmpegWarningSinkTests.swift:9` | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:77` | 3 | Missing-timestamp warning through `standardErrorWarning` |
| `Tests/CheapshotCoreTests/ImageEncoderTests.swift:15` | `Sources/CheapshotCore/Redact/ImageEncoder.swift:59` | 39 | `encode` across six formats, metadata allowlist and the raw-encoder seam |
| `Tests/CheapshotCoreTests/ImageLoaderTests.swift:17` | `Sources/CheapshotCore/OCR/ImageLoader.swift:15` | 9 | ImageIO loader pinned to NSImage output across EXIF orientations |
| `Tests/CheapshotCoreTests/JPEGExitTests.swift:15` | `Sources/CheapshotCore/Redact/JPEGExit.swift:50` | 20 | `JPEGExit.sealed` gate and mutation fuzz |
| `Tests/CheapshotCoreTests/LeakRegressionTests.swift:8` | `Sources/CheapshotPortable/Redaction/Redactor.swift:145` | 20 | `Redactor.redact` leak regressions; the source lives outside CheapshotCore |
| `Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift:23` | `Sources/CheapshotCore/OCR/ImageLoader.swift:15` | 1 | Measurement of `ImageLoader.load(path:)` against the old decode path |
| `Tests/CheapshotCoreTests/MarkupTextLeakTests.swift:14` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:734` | 27 | Text lane dispatch and markup-escaped secrets through `Pipeline.read` |
| `Tests/CheapshotCoreTests/MaskBlankNeighbourRecheckTests.swift:12` | `Sources/CheapshotCore/Mask/Masker.swift:345` | 11 | `Masker.flag` with blank OCR lines removed |
| `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:46` | `Sources/CheapshotCore/Mask/Masker.swift:230` | 22 | `Masker.boxes` and `mask` against the frozen main copy |
| `Tests/CheapshotCoreTests/MaskFenceCostMeasurementTests.swift:19` | `Sources/CheapshotCore/Mask/Masker.swift:230` | 1 | Cost measurement of `boxes` as fence lines grow |
| `Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:10` | `Sources/CheapshotCore/Mask/Masker.swift:345` | 12 | `flag` on rendered fence lines from `Layout.text` |
| `Tests/CheapshotCoreTests/MaskFenceTests.swift:8` | `Sources/CheapshotCore/Mask/Masker.swift:345` | 2 | Hits across OCR'd fence lines |
| `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:18` | `Sources/CheapshotCore/Mask/Masker.swift:997` | 4 | Floor-guard edges in the unbanded `mask` loop |
| `Tests/CheapshotCoreTests/MaskGateTests.swift:8` | `Sources/CheapshotCore/Mask/Masker.swift:757` | 17 | `refusesBlank` decision table and thin refusal |
| `Tests/CheapshotCoreTests/MaskRereadTests.swift:10` | `Sources/CheapshotCore/Mask/Masker.swift:345` | 42 | `flag`/`flagged` indexes and re-read rounds in `mask` |
| `Tests/CheapshotCoreTests/MaskSpanTests.swift:9` | `Sources/CheapshotCore/Mask/Masker.swift:345` | 46 | Multi-line and blank-split hits in `flag` |
| `Tests/CheapshotCoreTests/MaskTimingTests.swift:8` | `Sources/CheapshotCore/Mask/Masker.swift:230` | 1 | Timing of `boxes` on a 2,000-line page |
| `Tests/CheapshotCoreTests/MaskUnionCoverageTests.swift:7` | `Sources/CheapshotCore/Mask/Masker.swift:662` | 11 | `coveredByPaint` union coverage |
| `Tests/CheapshotCoreTests/MetadataCanaryTests.swift:26` | `Sources/CheapshotCore/Redact/ImageMetadata.swift:27` | 5 | Metadata canaries against the allowlist |
| `Tests/CheapshotCoreTests/OCRBandingMeasurementTests.swift:23` | `Sources/CheapshotCore/OCR/OCR.swift:123` | 1 | Band-height measurement through `ReadCoverage` |
| `Tests/CheapshotCoreTests/OCRBandingTests.swift:35` | `Sources/CheapshotCore/OCR/OCR.swift:123` | 9 | Banded read and mask on the card fixtures |
| `Tests/CheapshotCoreTests/OCRCallerPinTests.swift:8` | `Sources/CheapshotCore/OCR/OCR.swift:5` | 2 | Pins every `OCR.recognize*` caller and banding choice |
| `Tests/CheapshotCoreTests/OCRGeometryTests.swift:8` | `Sources/CheapshotCore/OCR/OCR.swift:566` | 11 | `pixels`/`normalized` inverses and word-cell statistics |
| `Tests/CheapshotCoreTests/OCRRetryDifferentialTests.swift:15` | `Sources/CheapshotCore/OCR/OCR.swift:363` | 5 | `shouldRetry` and `refusesBlank` against frozen main |
| `Tests/CheapshotCoreTests/OCRRetryTests.swift:8` | `Sources/CheapshotCore/OCR/OCR.swift:273` | 35 | `checked`, cold-start retry, thin check and screenshot heuristic |
| `Tests/CheapshotCoreTests/PDFLayerBoxesTests.swift:11` | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:36` | 17 | Text-layer boxes in raster pixel space |
| `Tests/CheapshotCoreTests/PDFLayerMissTests.swift:10` | `Sources/CheapshotCore/PDF/PDFSource.swift:173` | 4 | `layerMisses` boundaries |
| `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift:19` | `Sources/CheapshotCore/PDF/PDFSource.swift:129` | 8 | `pixelSize` cap, rotation and degenerate boxes |
| `Tests/CheapshotCoreTests/PDFRedactMeasurementTests.swift:23` | `Sources/CheapshotCore/Redact/RedactPDF.swift:185` | 1 | Per-page cost measurement of `Redact.pdf` |
| `Tests/CheapshotCoreTests/PDFSourceTests.swift:7` | `Sources/CheapshotCore/PDF/PDFSource.swift:50` | 27 | `PDFSource` rendering, lanes and page results |
| `Tests/CheapshotCoreTests/PDFWordPairTests.swift:11` | `Sources/CheapshotCore/PDF/PDFSource.swift:187` | 6 | `words` and `wordPairs` normalisation |
| `Tests/CheapshotCoreTests/PNGStreamTests.swift:16` | `Sources/CheapshotCore/Redact/ImageMetadata.swift:375` | 20 | `rebuildPNG` deflate stream checks |
| `Tests/CheapshotCoreTests/PipelineBandsGuardTests.swift:11` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:571` | 26 | `bandsShow` text-path guard |
| `Tests/CheapshotCoreTests/PipelineTests.swift:14` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:734` | 50 | `Pipeline.read` on images, PDFs and text |
| `Tests/CheapshotCoreTests/PixelRectTests.swift:9` | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:131` | 9 | `pixelRect` rotation mapping and `withoutWhitespace` |
| `Tests/CheapshotCoreTests/PublishTests.swift:9` | `Sources/CheapshotCore/Redact/Publish.swift:122` | 25 | `Redact.publish` no-clobber and cleanup |
| `Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:6` | `Sources/CheapshotCore/OCR/OCR.swift:64` | 8 | `userReadBudget` and the `CHEAPSHOT_READ_BUDGET` clamp |
| `Tests/CheapshotCoreTests/ReadBudgetTests.swift:11` | `Sources/CheapshotCore/OCR/OCR.swift:437` | 16 | `bounded` whole-read budget and request caps |
| `Tests/CheapshotCoreTests/RedactEngineTests.swift:21` | `Sources/CheapshotCore/Redact/Redact.swift:217` | 45 | `Redact.image` decisions with OCR stubbed |
| `Tests/CheapshotCoreTests/RedactImageTests.swift:24` | `Sources/CheapshotCore/Redact/Redact.swift:203` | 12 | `Redact.image` end to end with real Vision |
| `Tests/CheapshotCoreTests/RedactLargePageTests.swift:9` | `Sources/CheapshotCore/Redact/Redact.swift:203` | 1 | Large-page `Redact.image` banded read |
| `Tests/CheapshotCoreTests/RedactLinesFromTextTests.swift:23` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:149` | 17 | `redactLines` slot mapping from the redacted text |
| `Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:26` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:173` | 6 | `redactPages` page-marker and REDACTED pins |
| `Tests/CheapshotCoreTests/RedactLinesWithheldTests.swift:23` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:115` | 14 | Withheld lines when a rule match eats a newline |
| `Tests/CheapshotCoreTests/RedactOrientationTests.swift:18` | `Sources/CheapshotCore/OCR/ImageLoader.swift:89` | 2 | EXIF orientation matrix through decode, paint and encode |
| `Tests/CheapshotCoreTests/RedactPDFLiveTests.swift:17` | `Sources/CheapshotCore/Redact/RedactPDF.swift:162` | 2 | `Redact.pdf` end to end with real Vision |
| `Tests/CheapshotCoreTests/RedactPDFTests.swift:26` | `Sources/CheapshotCore/Redact/RedactPDF.swift:185` | 31 | `Redact.pdf` mutations with OCR stubbed |
| `Tests/CheapshotCoreTests/VerifyTests.swift:15` | `Sources/CheapshotCore/Redact/Verify.swift:77` | 15 | `Verify.encoded` pixel proof and re-read |
| `Tests/CheapshotCoreTests/VersionTests.swift:5` | `Sources/CheapshotCore/Version.swift:9` | 3 | Version and build stamp |
| `Tests/CheapshotCoreTests/VideoDedupeTests.swift:8` | `Sources/CheapshotCore/Video/VideoTranscriber.swift:41` | 5 | Dedupe, segment times and token similarity |
| `Tests/CheapshotCoreTests/VideoTranscriberTests.swift:4` | `Sources/CheapshotCore/Video/VideoTranscriber.swift:41` | 8 | `transcribe` with a scripted frame source |
| `Tests/CheapshotCoreTests/VisionGateTests.swift:10` | `Sources/CheapshotCore/OCR/VisionGate.swift:26` | 11 | Per-request Vision deadline and error policies |
| `Tests/CheapshotCoreTests/WarmUpTests.swift:8` | `Sources/CheapshotCore/OCR/WarmUp.swift:19` | 8 | Warm-up budget and hook constants |

### Support files

These files carry no tests of their own. They build fixtures or freeze a copy of main so the
differential tests have an oracle.

| Support file:line | Source file:line | Tests | Role |
|---|---|---|---|
| `Tests/CheapshotCoreTests/BandingFixtures.swift:31` | `Sources/CheapshotCore/OCR/OCR.swift:123` | 0 | Synthetic card fixtures for the banding tests |
| `Tests/CheapshotCoreTests/Fixtures/OrientationFixtures.swift:15` | `Sources/CheapshotCore/OCR/ImageLoader.swift:89` | 0 | 24 EXIF orientation fixtures for `RedactOrientationTests` |
| `Tests/CheapshotCoreTests/Fixtures/PDFFixtures.swift:19` | `Sources/CheapshotCore/Redact/RedactPDF.swift:185` | 0 | PDF pages and canaries for the `Redact.pdf` tests |
| `Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift:15` | `Sources/CheapshotCore/Mask/Masker.swift:34` | 0 | Frozen main `Masker` for `MaskDifferentialTests` |
| `Tests/CheapshotCoreTests/Frozen/OCRRetryMain2B15CBE.swift:11` | `Sources/CheapshotCore/OCR/OCR.swift:363` | 0 | Frozen main `shouldRetry` and `refusesBlank` |
| `Tests/CheapshotCoreTests/Frozen/ShouldRetryMain5B1767C.swift:7` | `Sources/CheapshotCore/OCR/OCR.swift:363` | 0 | Frozen earlier `shouldRetry` for the retry differential |

## Source files with no test file

| Source file:line | Indirect coverage | Note |
|---|---|---|
| `Sources/CheapshotCore/BuildInfo.swift:3` | `Tests/CheapshotCoreTests/VersionTests.swift:12` | The build stamp is read only through `cheapshotBuild`; no test targets this file directly |
| `Sources/CheapshotCore/Exports.swift:3` | Every test that imports `CheapshotCore` | A re-export of `CheapshotPortable`; no behaviour of its own |
| `Sources/CheapshotCore/Redact/RedactOCR.swift:6` | `Tests/CheapshotCoreTests/RedactEngineTests.swift:21`, `Tests/CheapshotCoreTests/VerifyTests.swift:15`, `Tests/CheapshotCoreTests/RedactPDFTests.swift:26` | The seam is passed as a scripted source into the redact and verify paths; no test file names it |
| `Sources/CheapshotCore/Video/FrameSource.swift:12` | `Tests/CheapshotCoreTests/VideoTranscriberTests.swift:4`, `Tests/CheapshotCoreTests/VideoDedupeTests.swift:8` | The protocol is conformed to by test doubles and `FFmpegFrameSource`; no test file targets it |

## Follow-ups

1. `RedactOCR.swift` has no direct test. Its default `fast` closure returns nil, which is the
   fail-closed path for an engine source that does not implement it (`Sources/CheapshotCore/Redact/RedactOCR.swift:15`).
   The engine's refusal of a nil fast probe is pinned with an explicit stub
   (`Tests/CheapshotCoreTests/RedactEngineTests.swift:500`). Two tests build a `RedactOCR` with
   the default (`RedactEngineTests.swift:881`, `VerifyTests.swift:42`), but in neither does the
   engine call it, so the default value itself is never executed. A one-line pin would make the
   default explicit; low priority.
2. `LeakRegressionTests` lives in `Tests/CheapshotCoreTests` but its subject is
   `Sources/CheapshotPortable/Redaction/Redactor.swift:145`, reached through the re-export. It may
   belong with the portable tests, or its header should say which target it covers.
3. The five environment-gated measurement files report as skipped in a normal run, and eight
   other files contain tests that can throw `XCTSkip`. A CI count of executed tests is therefore
   lower than the 783 above, and the gap should be stated wherever the
   counts are quoted.
4. `Mask/Masker.swift` carries 11 test files and 169 tests with no index tying each file to
   the CHE card it came from. This map gives the file-level picture; a card-level index would need
   the test headers.
5. No test file pins `BuildInfo.swift` on its own. `VersionTests` covers the empty source-tree
   stamp but not a stamped build, since `swift test` never stamps.
