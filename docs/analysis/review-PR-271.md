# Review of PR #271: tests for CLI, validators, rule files, the masker and PDF guards

Commit 4394c1c8, merged to main. Advisory review of a tests-only change. This document is the
only file the review writes. Test file lines are from 4394c1c8. `Runner.swift` line numbers below
are origin/main 53c6b837 lines; at 4394c1c8 the cited :414, :417, :421, :423, :451 and :498 are
:412, :415, :419, :421, :449 and :496.

## Summary

- The commit adds 11 test files and 3 test-floor files, 55 test methods in total, and changes no
  production source. No existing test and no existing expected output is edited, so the rule that
  redaction and masking may never hide less than main holds trivially: no production branch moved.
- The suites cover four areas: the CLI allow path and its private-directory checks
  (`Tests/CheapshotCLITests/`), the portable validators and rule-file reader
  (`Tests/CheapshotPortableTests/`), the masker PNG walker and pass selection plus the image
  encoder and PDF layer guards (`Tests/CheapshotCoreTests/`), and the default OCR closure in
  `RedactOCR`.
- The commit also adds floors at `scripts/test-floors/redaction/RuleFileLoadTests` (3),
  `scripts/test-floors/redaction/ValidatorsBoundaryTests` (4) and
  `scripts/test-floors/redaction/ValidatorsMisreadBodyTests` (8). Each count matches the number of
  test methods in its file.
- Method: read the whole change with `git show 4394c1c8`, then checked every assertion against the
  source it pins (`Runner.swift`, `Validators.swift`, `RuleFile.swift`, `Masker.swift`,
  `ImageEncoder.swift`, `PDFLayerBoxes.swift`, `RedactOCR.swift`). This review did not run the
  suite, because the task is docs-only; the commit's CI ran it before merge.
- The suites are otherwise sound. Fixtures are synthetic and assembled from the join marker, temp
  folders are per-test and removed in tearDown, the new CLI tests capture stdout and stderr
  instead of the real terminal, and the masker, image-encoder and OCR-default files state that no
  Vision call runs.

## Findings

1. `Tests/CheapshotCLITests/PrivateDirCheckTests.swift:1` says the file "Pins every refusal line
   `CLI.ensurePrivateDir` can give", but the owner line is never produced. State: a directory that
   exists, is a real directory, and belongs to another uid. `Runner.swift:421` then returns
   `"\(dir.path) belongs to another user"`, and no test in the commit asserts that string. The
   branch is cheap to reach: `CLI.ensurePrivateDir(URL(fileURLWithPath: "/"))` returns the owner
   line on a normal Mac, because the owner check at `Runner.swift:421` runs before the mode check
   at `Runner.swift:423`. If the owner branch were deleted, the whole suite would stay green: the
   call would fall through to the 755 line.

2. `Tests/CheapshotCoreTests/PDFLayerBoxesGuardTests.swift:144` asserts that `page.string` is nil
   on a zero-crop-box page. State: a PDFKit build that reports an empty string there instead of
   nil. The two `XCTAssertNil` calls fail while `layerLines`, `boxes` and `unplaced` are unchanged,
   so the test breaks on a platform detail the guard does not depend on. The pin that matters is
   `layerLines == 0` and no boxes, which `XCTAssertNil` does not need. Separately, the G21 branch
   itself is not isolated: with `crop.width > 0, crop.height > 0` removed from
   `PDFLayerBoxes.swift:40`, the same page still produces no selection lines, so the two
   `pin(..., holdsKey: false)` calls at `PDFLayerBoxesGuardTests.swift:146` and `:148` stay green.
   The comment at `:133-138` records this limit, but the card's branch remains unpinned.

3. `Tests/CheapshotCoreTests/ImageEncoderSealRefusalTests.swift:55` claims E10, the no-source arm
   at `ImageEncoder.swift:88`. State: `Data("x".utf8)` handed to `sealLossless` as the checked
   bytes. ImageIO still creates a source for junk bytes (`docs/analysis/test-gaps-image-io.md:127`
   records the probe), so the refusal comes from the frame-count guard at `ImageEncoder.swift:89`,
   not from the no-source arm. The assertion at `:57` checks only
   `.metadataCheck(["png:pixels"])`, which both arms produce, so E10's arm is not pinned. The test
   comment says "either way", which is accurate; the file header's "E10" claim is stronger than
   what the test proves.

4. `Tests/CheapshotCLITests/AllowEntryOpenFailureTests.swift:74` and `:91` assert that `outs` and
   `errs` are empty after `CLI.sweepStale`. State: any line printed inside `sweepStale`, whether
   through a CLIIO or a bare `print`. Neither test would notice, because `sweepStale` takes no
   CLIIO at all (`Runner.swift:451`), so nothing it does can append to those two arrays. The
   filesystem assertions in the same tests are the ones doing the work; the comment at `:60` says
   this honestly.

5. `Tests/CheapshotPortableTests/ValidatorsBoundaryTests.swift:27` pins one IBAN refusal (dashes)
   and one valid 22-character number, but the `15...34` window at `Validators.swift:28` has no
   edge case in any test: `ValidatorsTests.swift:34` pins only a 12-character too-short value.
   State: a valid 15-character Norwegian IBAN with the lower bound raised to 16. Narrowing the window
   is the direction that lets text through unredacted (widening only redacts more), and nothing pins
   a valid 15-character or 32 to 34-character IBAN, so every Norwegian IBAN would go out in clear
   while this file and the existing one stay green. Positive edge pins (a 15-character NO IBAN and
   the longest real IBAN) would catch it, alongside 14 and 35-character negatives. The Luhn test at `:14` does pin both edges of `13...19`, but
   all four inputs are all zeros, so the checksum loop at `Validators.swift:9-12` runs but its
   arithmetic is not pinned there; `ValidatorsTests.swift:7-8` covers the checksum, so the suite as a whole is covered.

## Test coverage

| File | Tests | What they pin |
|---|---|---|
| `Tests/CheapshotCLITests/AllowEntryOpenFailureTests.swift` | 3: `testWriteAllowEntryWithTMPDIRNamedByARegularFileReturnsNilAndPrintsOneLine`, `testSweepStaleOnAMissingFolderReturnsAndDeletesNothing`, `testSweepStaleOnARegularFileReturnsAndLeavesThatFileInPlace` | `writeAllowEntry` on a `$TMPDIR` named by a regular file (nil, one ENOTDIR line, holder bytes intact); `sweepStale` on a missing folder and on a regular file (returns, deletes nothing, plus a control sweep that does delete) |
| `Tests/CheapshotCLITests/AllowFailurePathTests.swift` | 4: `testTabInPdfPathExitsOneAndWritesNoAllowFile`, `testTextFileNamedPngExitsOneWithNothingAllowed`, `testTmpdirBelowRegularFileExitsOneWithCannotCheck`, `testTabInPngPathExitsOneAndLeavesNoCopy` | `allow` exit 1 with no allow file for a tab in a PDF path; exit 1 with "nothing was allowed" for a text file named `.png`; exit 1 with "cannot check" when `$TMPDIR` is a regular file; exit 1 for a tab in a PNG path with the copy removed and the folder left empty |
| `Tests/CheapshotCLITests/PrivateDirCheckTests.swift` | 8: `testMissingDirIsCreatedWithMode0700AndReturnsNil`, `testExistingDirAt0700ReturnsNil`, `testRegularFileIsRefused`, `testSymlinkToADirIsRefusedWithTheSameLine`, `testDirAt0755IsRefusedWithTheChmodHint`, `testQuotedPathShowsApostropheSplice`, `testMissingParentGivesCannotCreateLine`, `testPathUnderARegularFileGivesCannotCheckLine` | `ensurePrivateDir` creating 0700, accepting an existing 0700 folder, refusing a regular file, refusing a symlink to a real 0700 folder, refusing 0755 with the chmod hint, the `'` splice in the quoted hint, the "cannot create" line for a missing parent, and the "cannot check" line for a path below a regular file |
| `Tests/CheapshotCoreTests/ImageEncoderSealRefusalTests.swift` | 5: `testBMPShorterThanAHeaderIsRefused`, `testBMPWithoutTheBMMagicIsRefused`, `testBMPWithAMatchingDeclaredSizeHasNoViolations`, `testSealLosslessRefusesJunkCheckedBytes`, `testSealLosslessRefusesAPNGOfTheWrongSize` | `bmpViolations` on fewer than 6 bytes, on bytes without the BM magic (including a wrong second byte), and on a matching declared size (plus a real encoded BMP and one appended byte); `sealLossless` on junk checked bytes and on a valid PNG of the wrong size, with the same bytes passing for the canvas they were made for |
| `Tests/CheapshotCoreTests/MaskerPNGChunkTests.swift` | 6: `testUnderEightBytesThrowsNotAPNG`, `testWrongSignatureThrowsNotAPNG`, `testChunkLengthPastTheEndThrowsTruncated`, `testBytesAfterIENDThrowTrailing`, `testRoundTripDropsTextKeepsImageChunksInOrder`, `testAllMetadataChunkKindsDrop` | `dropMetadataChunks` on under 8 bytes, a wrong signature, a chunk length past the end, bytes after IEND, a round trip that drops tEXt and keeps IHDR, IDAT and IEND byte for byte, and every metadata chunk kind in `Masker.metadataChunks` |
| `Tests/CheapshotCoreTests/MaskerPassKindTests.swift` | 6: `testBandedOnAShortImageReadsNothing`, `testMainOnATallImageSkipsTheBandedClosures`, `testAllOnATallImageAddsOneSetAndCallsTheBandedClosures`, `testBandedOnATallImageSkipsTheMainClosures`, `testTheBandedSetHoldsEachAlternateAsItsOwnPlainPage`, `testAllOnAShortImageSkipsTheBandedClosures` | `Masker.passes` for `.banded` and `.all` on a one-band image (no banded closure runs), `.main` and `.all` on a tall image, `.banded` on a tall image, the language-correction flags, and each alternate as its own plain page |
| `Tests/CheapshotCoreTests/PDFLayerBoxesGuardTests.swift` | 5: `testDpiZeroReadsNoLayerAndCountsThePageHit`, `testDpiNaNReadsNoLayerAndCountsThePageHit`, `testDpiInfinityReadsNoLayerAndCountsThePageHit`, `testNegativeDpiReadsNoLayerAndCountsThePageHit`, `testEmptyCropBoxReadsNoLayerAndHasNoPageText` | `PDFLayerBoxes.boxes` with dpi 0, NaN, infinity and a negative finite dpi (no layer read, the page hit counted unplaced), and with an empty crop box (no layer read, no boxes, no page text) plus a normal-crop contrast |
| `Tests/CheapshotCoreTests/RedactOCRDefaultTests.swift` | 3: `testDefaultFastClosureAnswersNil`, `testDefaultFastClosureAnswersNilAtEveryFloor`, `testStatedFastClosureOverridesTheDefault` | the omitted `fast` closure answering nil without throwing, nil at floors 0 and 1, and a stated `fast` closure overriding the default |
| `Tests/CheapshotPortableTests/RuleFileLoadTests.swift` | 3: `testLoadOnV1ArrayFile`, `testLoadRejectsV2ObjectFile`, `testLoadContentsReadsV2ObjectFile` | `RuleFile.load` on a v1 array from disk, `load` rejecting a v2 object with the array message, and `loadContents` reading a v2 object at both strictness levels with the expected version, preset, disabled list, user preset and custom rule, with no warnings |
| `Tests/CheapshotPortableTests/ValidatorsBoundaryTests.swift` | 4: `testLuhnLengthWindow`, `testIbanDashesVersusSpaces`, `testBasicAuthEmptyStringAndEmptyUser`, `testLooksLikeSecretVeryShortInput` | the Luhn 13 to 19 window at 12, 13, 19 and 20 digits; a dashed IBAN refused and a spaced one accepted; `basicAuth` on an empty string and on a leading colon; `looksLikeSecret` on an empty string and one character |
| `Tests/CheapshotPortableTests/ValidatorsMisreadBodyTests.swift` | 8: `testAcceptsBalancedBody`, `testAcceptsStrippedSeparators`, `testRejectsTooFewUpperCaseLetters`, `testRejectsNoDigit`, `testRejectsNoDigitWhenEveryOtherGuardPasses`, `testRejectsNoLowerCase`, `testRejectsNoUpperCase`, `testRejectsEmptyBody` | `misreadGitHubBody` accepting a balanced body and stripped separators, and rejecting too few upper-case letters, a letters-only prose body, a body with every other guard passing but no digit, no lower case, no upper case, and an empty body |

Branches the commit leaves without a test, in the code its suites touch:

- `Runner.swift:421`, the "belongs to another user" line (finding 1).
- `Runner.swift:414`, the `errno == EEXIST` fallback in the mkdir path: only a concurrent creator
  between the lstat and the mkdir reaches it, and no test forces that race.
- `Runner.swift:417`, the bare "cannot check" line after a mkdir that succeeded: only a failing
  lstat after a successful mkdir reaches it, and no test forces that.
- `Runner.swift:498`, the short-write line for the allow file: no test forces a short write.
- `PDFLayerBoxes.swift:40`, the `crop.width > 0, crop.height > 0` condition (finding 2).
- `ImageEncoder.swift:88`, the no-source arm (finding 3).
- `Validators.swift:28`, the IBAN window edges (finding 5).
- `Masker.passes` error propagation: no test makes one of the seven closures throw, so a throw
  through `passes` is unpinned. `.main` on a one-band image is also not tested on its own, though
  `.all` on the same fixture at `MaskerPassKindTests.swift:128` covers the plan-empty guard.

Not gaps: the copy half of the control-character check in `writeAllowEntry` is pinned by
`Tests/CheapshotCLITests/MaskTests.swift:249`, and the symlink and directory skip in `sweepStale`
is pinned by `MaskTests.swift:326-355`, so neither needed a new test here. The `.live` fast closure
is outside these files; the source comment at `RedactOCR.swift:17-19` assigns that pin to
`OCRCallerPinTests`.

## Verdict

Advisory: approve as merged. The change is additive, no production code moved, and the three
floors match the test counts, so the commit cannot weaken redaction. The five findings are small
and none blocks anything:

- One missing assertion is cheap to add: `ensurePrivateDir` on `/` pins the owner line.
- One assertion over-specifies PDFKit (nil versus empty page text) and one branch (the empty crop
  box guard) is pinned only by outcome.
- The file header claims E10 while the junk test lands on E11; the gap doc already records that
  E10 cannot be reached directly.
- The sweepStale output assertions cannot fail, and the IBAN window edges are still unpinned.

Suggested follow-ups, in order: a `PrivateDirCheckTests` case for the owner line; a
`PDFLayerBoxesGuardTests` case that fails if the crop condition is removed (for example by
asserting the guard through a page whose `page.string` is empty but whose selection would be
non-empty, if PDFKit can produce one), with the nil `page.string` assertion relaxed; an IBAN
35-character case; and a `passes` throw-propagation case. Every acceptance item in the task is
met by this document: the four sections are present in order, each finding cites file:line and the
input or state that exposes it, and the test coverage names every added test and the branches left
untested.
