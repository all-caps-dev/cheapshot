# Test gaps: ImageLoader and ImageEncoder (CHE-583)

## Summary

Scope: current tree origin/main e5a2ec19 (the doc was built on 6f0ac742 and rebased; every
file:line below is checked against e5a2ec19). Advisory, read-only. Covers
`Sources/CheapshotCore/OCR/ImageLoader.swift` and `Sources/CheapshotCore/Redact/ImageEncoder.swift`
against `Tests/CheapshotCoreTests/ImageLoaderTests.swift` and
`Tests/CheapshotCoreTests/ImageEncoderTests.swift`, plus the other test targets and CI that reach the
same code (`MaskTests`, `PipelineParityTests`, `MetadataCanaryTests`, `.github/workflows/ios-core.yml`).
No source and no test was changed. No test was run for this doc.

- ImageLoader: 6 untested branches or error arms. The decode and orientation happy paths are well
  covered: all 8 EXIF orientations across PNG, JPEG and HEIC, path vs data, `decodeFile` parity,
  out-of-range and missing orientation, frame counting, junk and missing input (including the
  "ImageIO makes a source but it has no frames" arm), the NSImage pixel-for-pixel parity, the SVG
  AppKit fallback, and the iOS `#else` arm (ios-core CI). The gaps are: `pixelSize(data:)` on bad
  data, the frame-present-but-no-image arm of `decode`, the metadata-absence arms of
  `orientedSize`, `upright`'s context-failure arm, and the AppKit fallback's two inner guards.
- ImageEncoder: 17 untested branches or error arms. The metadata and seal paths are heavily
  covered: the allowlist, PNG and JPEG scrubbers and checkers, `JPEGExit`, the lossless seal,
  auxiliary data, thumbnails, type and size mismatches, quality clamping for finite values, and the
  PNG stream checks. The gaps are defensive nil and failure arms: canvas creation failure,
  `premultipliedBytes` nil, `rawEncode`'s ImageIO failure arms, `sealLossless`'s parse, count and
  size guards, `sealJPEG`'s final equality guard, `bmpViolations`' short-file arm, `canWrite`'s nil
  fallback, and two `Failure.description` strings.
- Most encoder gaps cannot be reached through the public `encode` entry point with a valid image.
  The ones a test can reach directly: non-finite quality (`clamped`), a short BMP, the
  `sealLossless` and `sealJPEG` guards called directly with a two-frame or differently-sized
  checked file, and the two `Failure.description` strings.

TLDR: the main decode and encode paths are tested; what is left is almost all failure handling,
and about eight of the 23 gaps (L4, E1, E11, E12, E14, E15, E17, and L8 with a crafted file) can
be closed with direct calls (E10 cannot: junk bytes land on E11, so its arm stays defensive).

## Covered paths

### ImageLoader

| Covered path | Source | Test |
|---|---|---|
| Decode and oriented size on orientations 1 to 8, PNG, JPEG, HEIC | ImageLoader.swift:67-81 | ImageLoaderTests.testDecodeTurnsEveryOrientationUpright |
| Orientation 1 returns ImageIO's decode untouched | ImageLoader.swift:70 | ImageLoaderTests.testOrientationOneIsTheFileDecodedAsIs |
| `load(data:)` matches `load(path:)` | ImageLoader.swift:21-23 | ImageLoaderTests.testLoadDataMatchesLoadPath |
| `decodeFile` matches `load(path:)` on every orientation, frames == 1 | ImageLoader.swift:37-40 | ImageLoaderTests.testDecodeFileMatchesLoadPathOnEveryOrientation |
| Out-of-range orientation (0 and 9) is upright | ImageLoader.swift:57 | ImageLoaderTests.testOutOfRangeOrientationIsUprightOnBothPaths |
| Missing orientation key defaults to 1 (a PNG written with no orientation carries no key) | ImageLoader.swift:56 | MaskTests.testBoxesLandOnTheUprightTextOnEveryOrientation (`decodeFile` on the no-orientation `upright.png` fixture, MaskTests.swift:153) |
| Two-frame count and junk or missing file refusal | ImageLoader.swift:37-40 | ImageLoaderTests.testDecodeFileCountsFramesAndRefusesJunk |
| Junk and missing input returns nil | ImageLoader.swift:15-23, 27-30 | ImageLoaderTests.testUnreadableInputIsNil |
| Source made but `decode` nil (ImageIO makes a 0-frame source for junk, empty data and SVG) | ImageLoader.swift:16-17, 22, 38, 68 | ImageLoaderTests.testUnreadableInputIsNil (ImageLoaderTests.swift:170, 173), testDecodeFileCountsFramesAndRefusesJunk (:163), testSVGStillLoadsThroughTheAppKitFallbackOnMacOS (:200, :206) |
| `pixelSize(path:)` falls back after `orientedSize` nil | ImageLoader.swift:28-29, 76 | ImageLoaderTests.testSVGStillLoadsThroughTheAppKitFallbackOnMacOS (ImageLoaderTests.swift:204), testUnreadableInputIsNil (:171) |
| `upright` default arm (orientation 1 returns the input) | ImageLoader.swift:103 | MaskTests.testBoxesLandOnTheUprightTextOnEveryOrientation (MaskTests.swift:155-159, `inverse` is 1 when `o` is 1) |
| NSImage pixel parity on every orientation | ImageLoader.swift:67-111 | ImageLoaderTests.testImageIODecodeMatchesNSImagePixelForPixelOnEveryOrientation |
| SVG through the AppKit fallback, and refusal by `decodeFile` | ImageLoader.swift:117-126 | ImageLoaderTests.testSVGStillLoadsThroughTheAppKitFallbackOnMacOS |
| iOS `#else return nil` arm | ImageLoader.swift:127-128 | ImageLoaderTests.testUnreadableInputIsNil (junk and missing `load(path:)`, ImageLoaderTests.swift:170-172) on the iOS Simulator via ios-core.yml:47 (daily and by hand, not per PR) |

### ImageEncoder

| Covered path | Source | Test |
|---|---|---|
| Round trip for all six formats, opaque and transparent | ImageEncoder.swift:59-70 | ImageEncoderTests.testEachFormatDecodesBackToTheSamePixels |
| HEIC refuses any transparency | ImageEncoder.swift:215 | ImageEncoderTests.testTransparentCanvasIsRefusedAsHEIC |
| Caller image is always redrawn | ImageEncoder.swift:270-283 | ImageEncoderTests.testEncoderAlwaysRedrawsIntoAFreshCanvas |
| Colour under alpha 0 and above partial alpha | ImageEncoder.swift:278, 302-315 | ImageEncoderTests.testColourUnderZeroAlphaNeverReachesTheFile, testColourAbovePartialAlphaNeverReachesAnyExit |
| Portable scrubbers accept ImageIO layouts | ImageEncoder.swift:168-219 | ImageEncoderTests.testTightenedScrubbersAcceptImageIOLayouts |
| BMP declared size and appended bytes | ImageEncoder.swift:225-230 | ImageEncoderTests.testBMPWithAppendedBytesIsCaught |
| Allowlist, thumbnail, auxiliary, type and size refusal | ImageEncoder.swift:168-219 | ImageEncoderTests.testOutputPropertiesAreOnTheAllowlistInEveryFormat, testNoEmbeddedThumbnailInAnyFormat, testWrittenFilesCarryOneFrameAndNoAuxiliaryData, testRawEncoderThatCopiesDepthOrAGainMapIsRefused, testRawEncoderThatAddsGPSIsAMetadataCheckFailure, testRawEncoderThatAddsAThumbnailIsAMetadataCheckFailure, testRawEncoderWithTheWrongSizeIsCaughtInEveryFormat, testRawEncoderThatWritesAnotherTypeIsCaught |
| Destination properties are quality and no thumbnail only | ImageEncoder.swift:232-238 | ImageEncoderTests.testDestinationPropertiesAreQualityAndNoThumbnailOnly |
| Wide gamut and 16-bit input comes out 8-bit sRGB | ImageEncoder.swift:270-283 | ImageEncoderTests.testWideGamutSixteenBitInputComesOutEightBitSRGB |
| Stripper that returns its input or throws is caught | ImageEncoder.swift:174-191 | ImageEncoderTests.testStripperThatReturnsItsInputIsCaught |
| Quality clamped for finite values (0.0, 0.1, 2.0, 3.0) | ImageEncoder.swift:259-263 | ImageEncoderTests.testQualityIsClampedAndOnlyLossyFormatsUseIt, testJPEGOutputIsTheExitsOwnEncodeOfTheCanvas |
| PNG IDAT stream checks and rebuild | ImageEncoder.swift:183-189 | ImageEncoderTests.testHandBuiltPNGStreamFixturesAreJudgedOneByOne, testTrailingBytesInsideIDATAreAMetadataCheckFailure, testRealImageIOPNGStreamsPass |
| APP2 refusal at the JPEG exit | ImageEncoder.swift:204 | ImageEncoderTests.testAnyAPP2IsRefusedAtTheJPEGExit, testImageIOWritesNoAPP2ForTheEncodersCanvas |
| Missing or wrong JPEG frame header | ImageEncoder.swift:195-196 | ImageEncoderTests.testJPEGWithNoFrameHeaderFoundIsASizeViolation |
| JPEG and lossless rebuild seals | ImageEncoder.swift:86-132 | ImageEncoderTests.testJPEGFromAnotherPictureIsRefusedAtTheExit, testLosslessFileFromAnotherPictureIsRefusedOnItsPixels, testLosslessOutputDecodesToTheCanvas, testLosslessPartialAlphaPassesTheSeal, testTIFFAndBMPWithColourUnderTransparencyAreRefused, testTIFFAndBMPOutputIsTheExitsOwnEncodeOfTheCanvas, testJPEGOutputIsTheExitsOwnEncodeOfTheCanvas |
| HEIC Headroom allowlist arm (in ImageMetadata, reached from ImageEncoder.swift:215) | ImageMetadata.swift:125, 143 | ImageEncoderTests.testHeadroomIsAllowedOnlyAsTheNumberOne |

## Gaps

Each row is one branch or error arm that no existing test exercises or asserts. The nearest existing
test is named for orientation, not as proof. IDs keep the build's numbering, so struck IDs are
missing from the tables.

Struck in the review (a test already exercises the branch; see Covered paths):

- L1 (ImageLoader.swift:16-17, fallback after a non-nil source whose `decode` is nil): ImageIO makes
  a 0-frame source for the SVG and for junk (measured in the review with a standalone ImageIO probe
  on macOS), so ImageLoaderTests.swift:200-201 and :170 take exactly this arm.
- L2 (ImageLoader.swift:22, `load(data:)` source but `decode` nil): `Data()` also yields a 0-frame
  source, so ImageLoaderTests.swift:173 takes it.
- L3 (ImageLoader.swift:29, `pixelSize(path:)` fallback after `orientedSize` nil): the SVG has a
  0-frame source, so ImageLoaderTests.swift:204 takes it.
- L5 (ImageLoader.swift:38, `decodeFile` with a source but `decode` nil): ImageLoaderTests.swift:163
  (junk) and :206 (SVG).
- L6 (ImageLoader.swift:56, missing orientation defaults to 1): a PNG written with no orientation
  has no key (measured), so MaskTests.swift:153 and every no-tag PNG load take it. The build's note
  named the two-frame TIFF, but ImageIO reports Orientation 1 for a TIFF, so that fixture does not.
- L9 (ImageLoader.swift:103, `upright` default arm): MaskTests.swift:155-159 calls
  `ImageLoader.upright(upright, orientation: 1)` when `o` is 1.
- L13 (ImageLoader.swift:128, iOS `#else return nil`): ImageLoaderTests.testUnreadableInputIsNil runs
  on the iOS Simulator in ios-core.yml:47 and asserts nil for junk and missing paths (:170-172).

### ImageLoader

| ID | Branch or error path | Source | Nearest existing test | Note |
|---|---|---|---|---|
| L4 | `pixelSize(data:)` returns nil for unreadable data | ImageLoader.swift:43-44 | ImageLoaderTests.testUnreadableInputIsNil | `pixelSize(data:)` is only called with a valid JPEG, PNG or HEIC (ImageLoaderTests.swift:102). |
| L7 | `decode` guard: frames present but `CGImageSourceCreateImageAtIndex` returns nil | ImageLoader.swift:68 | ImageLoaderTests.testDecodeFileCountsFramesAndRefusesJunk | Softened in review: the zero-frame half of this guard is covered (SVG at ImageLoaderTests.swift:200, junk at :163); only a source with a frame count above 0 that still fails to decode (a truncated file, say) is untested. |
| L8 | `orientedSize` guard: no properties, no PixelWidth, no PixelHeight | ImageLoader.swift:77-79 | ImageLoaderTests.testUnreadableInputIsNil | Softened in review: the zero-frame arm at :76 is covered (SVG and junk `pixelSize(path:)`); the three metadata-absence arms are not separated. |
| L10 | `upright` returns nil when the sRGB space or the context cannot be made | ImageLoader.swift:105-107 | ImageLoaderTests.testDecodeTurnsEveryOrientationUpright | Defensive; never fails at the fixture sizes. |
| L11 | `appKitFallback`: NSImage loads but `cgImage(forProposedRect:...)` is nil | ImageLoader.swift:124 | ImageLoaderTests.testSVGStillLoadsThroughTheAppKitFallbackOnMacOS | The SVG test takes the success arm only; junk fails earlier at `NSImage(contentsOfFile:)` (:123). |
| L12 | `appKitFallback`: `representations.first` is nil | ImageLoader.swift:125 | ImageLoaderTests.testSVGStillLoadsThroughTheAppKitFallbackOnMacOS | The SVG test takes the success arm only; defensive, since a non-nil `cgImage` implies a representation in practice. |

### ImageEncoder

| ID | Branch or error path | Source | Nearest existing test | Note |
|---|---|---|---|---|
| E1 | `clamped`: non-finite quality returns the default | ImageEncoder.swift:261 | ImageEncoderTests.testQualityIsClampedAndOnlyLossyFormatsUseIt | Tests pass 0.0, 0.1, 0.5, 1.0, 2.0 and 3.0 (ImageEncoderTests.swift:804-808, 1162); NaN and infinity are never passed. |
| E2 | `sRGBCanvas` guard: zero side, no sRGB space, no context | ImageEncoder.swift:272-275 | ImageEncoderTests.testEncoderAlwaysRedrawsIntoAFreshCanvas | Every fixture is at least 1x1, and the sRGB space and context never fail for it, so the throw arm is never taken. |
| E3 | `sRGBCanvas`: `ctx.data` is nil | ImageEncoder.swift:279 | ImageEncoderTests.testEncoderAlwaysRedrawsIntoAFreshCanvas | Defensive; not triggerable with the fixtures. |
| E4 | `sRGBCanvas`: `ctx.makeImage()` is nil | ImageEncoder.swift:281 | ImageEncoderTests.testEncoderAlwaysRedrawsIntoAFreshCanvas | Defensive; not triggerable with the fixtures. |
| E5 | `premultipliedBytes`: no sRGB space returns nil | ImageEncoder.swift:109 | ImageEncoderTests.testLosslessOutputDecodesToTheCanvas | sRGB is always available, so the arm is defensive. |
| E6 | `premultipliedBytes`: context creation fails returns nil | ImageEncoder.swift:111-117 | ImageEncoderTests.testLosslessOutputDecodesToTheCanvas | Defensive; not triggerable with a valid nonzero image. |
| E7 | `rawEncode`: `canWrite` false throws `.unsupported` | ImageEncoder.swift:144 | ImageEncoderTests.testEachFormatDecodesBackToTheSamePixels | On macOS every format is writable; where HEIC is not, `writable()` (ImageEncoderTests.swift:111-121) filters it out before `rawEncode` is called, so the arm is not reached. |
| E8 | `rawEncode`: destination creation nil throws `.unsupported` | ImageEncoder.swift:146-148 | ImageEncoderTests.testEachFormatDecodesBackToTheSamePixels | Never seen on a supported format. |
| E9 | `rawEncode`: finalize false throws `.encode` | ImageEncoder.swift:150-152 | ImageEncoderTests.testEachFormatDecodesBackToTheSamePixels | Softened in review: on the iOS Simulator a HEIC encode may fail with `.encode`, which the tests turn into a printed skip (ImageEncoderTests.swift:157-164, MetadataCanaryTests.swift:134-150), so the arm may run in ios-core but nothing asserts it; on macOS no fixture makes finalize fail. |
| E10 | `sealLossless`: checked bytes make no source | ImageEncoder.swift:88 | ImageEncoderTests.testLosslessFileFromAnotherPictureIsRefusedOnItsPixels | Defensive: ImageIO made a source even for empty and junk bytes in the review's probe, so junk lands on the frame-count guard (:89) instead. Through `encode` junk never reaches here. |
| E11 | `sealLossless`: frame count is not 1 | ImageEncoder.swift:89 | ImageEncoderTests.testLosslessFileFromAnotherPictureIsRefusedOnItsPixels | A zero-frame or two-frame checked file is never passed. |
| E12 | `sealLossless`: decoded nil, size mismatch, or `premultipliedBytes` nil | ImageEncoder.swift:90-92 | ImageEncoderTests.testLosslessFileFromAnotherPictureIsRefusedOnItsPixels | That test takes `got != want` only. Through `encode` a wrong size is refused earlier by the allowlist (`size`, :215), so this size arm is not reached. |
| E13 | `sealLossless`: `rawEncode` failure makes `own` nil and throws `:rebuild` | ImageEncoder.swift:97-99 | ImageEncoderTests.testTIFFAndBMPWithColourUnderTransparencyAreRefused | That test takes `own != checked`; the `own == nil` arm is not taken. |
| E14 | `sealJPEG`: `sealed != checked` throws `jpeg:rebuild` | ImageEncoder.swift:130 | ImageEncoderTests.testJPEGFromAnotherPictureIsRefusedAtTheExit | That test's `jpeg:rebuild` comes from the `JPEGExit.Refusal` catch at 127-129 (JPEGExit.swift:64). Through `encode` the guard is unreachable: `sealed` is the stripped reference that equals the stripped `raw`, and `checked` is the same strip of `raw`. |
| E15 | `bmpViolations`: fewer than 6 bytes | ImageEncoder.swift:227 | ImageEncoderTests.testRawEncoderThatWritesAnotherTypeIsCaught | That test's PNG stand-in takes the not-"BM" half of the same guard; the short-file half is never passed. |
| E16 | `canWrite`: a nil type list falls back to `[]` | ImageEncoder.swift:254 | ImageEncoderTests.testEachFormatDecodesBackToTheSamePixels | The system list is never nil in practice; defensive. |
| E17 | `Failure.description` for `.unsupported` and `.encode` | ImageEncoder.swift:49-50 | ImageEncoderTests.testRawEncoderThatAddsGPSIsAMetadataCheckFailure | Only the `.metadataCheck` text is asserted, indirectly (it must not contain `40.7`). |

## Suggested tests

One test name and one assertion per gap. Tests marked defensive assert what can be observed; the arm
itself may need a direct call or a crafted fixture.

### ImageLoader

L4. `testPixelSizeOfUnreadableDataIsNil`: assert `ImageLoader.pixelSize(data: Data("not an image".utf8))`
    is nil.
L7. `testDecodeRefusesAFrameThatCannotBeDecoded`: assert `ImageLoader.decode(src)` is nil for a source
    with `CGImageSourceGetCount(src) > 0` whose first frame does not decode (a PNG cut off inside
    IDAT, say), or record the arm as defensive if no such file can be built.
L8. `testOrientedSizeNeedsBothPixelDimensions`: assert `ImageLoader.orientedSize(src)` is nil for a
    source whose properties lack `PixelHeight` (a crafted file), or record the arm as defensive.
L10. `testUprightReturnsNilWhenTheContextCannotBeMade`: assert `ImageLoader.upright(image, orientation: 6)`
     is nil for a size CoreGraphics cannot allocate, or, if no such size is practical, assert it is
     non-nil for the 300x100 fixture and record the arm as defensive.
L11. `testAppKitFallbackRefusesAnImageWithoutACGImage`: assert `ImageLoader.load(path:)` is nil for a file
     NSImage loads whose `cgImage(forProposedRect:context:hints:)` is nil.
L12. `testAppKitFallbackRefusesAnImageWithNoRepresentation`: assert `ImageLoader.load(path:)` is nil for a
     file whose `NSImage` has an empty `representations` array, or record the arm as defensive.

### ImageEncoder

E1. `testNonFiniteQualityUsesTheDefault`: assert `ImageEncoder.clamped(.nan) == RedactDefaults.quality`
    and `ImageEncoder.clamped(.infinity) == RedactDefaults.quality`.
E2. `testZeroSizedImageIsRefused`: call `sRGBCanvas` and assert it throws `Failure.encode` for a zero
    side if a 0-wide `CGImage` can be made; otherwise record the arm as defensive.
E3. `testSRGBCanvasRequiresABackingStore`: assert `sRGBCanvas` throws `Failure.encode` when `ctx.data` is
    nil; if not triggerable, assert it returns an image for a 1x1 canvas and record the arm as defensive.
E4. `testSRGBCanvasRequiresAnImage`: assert `sRGBCanvas` throws `Failure.encode` when `makeImage()` returns
    nil; same defensive fallback assertion as E3 if not triggerable.
E5. `testPremultipliedBytesWithoutSRGBIsNil`: assert `premultipliedBytes` is nil when no sRGB space is
    available; if not triggerable, assert it returns bytes for a 1x1 sRGB image and record the arm as
    defensive.
E6. `testPremultipliedBytesWithoutAContextIsNil`: assert `premultipliedBytes` is nil when the context
    cannot be made; same defensive fallback assertion as E5 if not triggerable.
E7. `testRawEncodeReportsAMissingEncoder`: on a system without a HEIC encoder, assert `rawEncode` throws
    `Failure.unsupported(.heic)`; on macOS, assert `canWrite(.heic)` is true.
E8. `testRawEncodeReportsADestinationFailure`: assert `rawEncode` throws `Failure.unsupported` when
    `CGImageDestinationCreateWithData` returns nil.
E9. `testRawEncodeReportsAFinalizeFailure`: assert `rawEncode` throws `Failure.encode` when
    `CGImageDestinationFinalize` returns false.
E10. `testSealLosslessRefusesJunkCheckedBytes`: assert `sealLossless(Data("x".utf8), as: .png, canvas: canvas,
     quality: 1)` throws `Failure.metadataCheck(["png:pixels"])`; this lands on :89, so record the
     source-nil arm at :88 as defensive.
E11. `testSealLosslessRefusesTwoFrames`: assert `sealLossless(twoFrameTIFF, as: .tiff, canvas: canvas,
     quality: 1)` throws `Failure.metadataCheck(["tiff:pixels"])`.
E12. `testSealLosslessRefusesADifferentSize`: assert `sealLossless(cleanTIFFOfAnotherSize, as: .tiff,
     canvas: canvas, quality: 1)` throws `Failure.metadataCheck(["tiff:pixels"])`.
E13. `testSealLosslessRefusesWhenTheRebuildEncodeFails`: assert `sealLossless` throws
     `Failure.metadataCheck(["tiff:rebuild"])` when `rawEncode` cannot run.
E14. `testSealJPEGRefusesBytesThatDifferFromTheCheckedOnes`: assert
     `sealJPEG(cleanJPEG, checked: cleanJPEG + Data("x".utf8), canvas: canvas, quality: 1)` throws
     `Failure.metadataCheck(["jpeg:rebuild"])`.
E15. `testBMPShorterThanAHeaderIsRefused`: assert `ImageEncoder.bmpViolations(Data([0x42, 0x4D]))` equals
     `["bmp:filesize"]`.
E16. `testCanWriteWithNoTypeListIsFalse`: assert `canWrite` is false when
     `CGImageDestinationCopyTypeIdentifiers` returns nil; otherwise assert `canWrite(.png)` is true and
     record the arm as defensive.
E17. `testFailureDescriptionsNameTheFormat`: assert `Failure.unsupported(.heic).description == "this
     system cannot write heic files"` and `Failure.encode("why").description == "why"`.
