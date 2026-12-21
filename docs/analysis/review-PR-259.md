# Review: PR #259, edge-case tests for FFmpeg, video, text, pipeline, image and OCR

Advisory review of merged commit f66762d5 ("tests: FFmpeg, video, text, pipeline, image and OCR
edge cases (8 cards)"). Read-only: no source, test or expected output was changed. Every line
number below is a line the commit adds, or the source line it drives at f66762d5; later commits have
moved some of the source lines.

## Summary

The commit adds eight test files (674 lines, no production code) and targets 24 items across four gap
documents (the squash message numbers the 12 video items; the other ids come from the test file
headers): video items 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 14 and 15;
clipboard and pipeline G11, G12, G13 and G7, G8, G10; image L4, E1 and E17; OCR G1, G4 and G10.
Twenty-three are fully closed; video item 7 is closed only in part (see F1).
The tests use stub ffmpeg shell scripts, synthetic images and pure functions, so none needs a real
video file or a Vision request.

I ran the eight new classes with a filter, not the full suite: 25 tests, 0 failures (2026-12-11
00:25 local). The assertions pin the exact failure text, the temp-dir removal, the warning count
and the positive controls the gap documents asked for. I found no production defect and no
redaction or masking change. Three advisory findings are coverage or assertion-strength notes, not
bugs.

TLDR: keep the commit; video item 7 is only half closed, and items 4, 12, 13 and 16 stay open by
design.

## Findings

### F1. Video item 7 is half closed: the listing fallback is untested (coverage, low)

`Tests/CheapshotCoreTests/FFmpegExtractEdgeTests.swift:121`
(`testNoJPEGFilesGivesEmptyResultAndNoWarning`) passes an existing, readable frame directory. That
means `try? FileManager.default.contentsOfDirectory` at
`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:149` never takes its nil branch.

State that fails it: the frame directory is removed, or becomes unreadable, before `extract` lists
it. `contentsOfDirectory` throws, the `try?` gives `[]`, and `extract` returns an empty result with
no warning. No test drives that state. Gap item 7 named both the zero-`.jpg` case and the `try?`
fallback; only the first is pinned.

### F2. The seek launch-failure test bypasses the user path (coverage scope, low)

`Tests/CheapshotCoreTests/FFmpegErrorPathTests.swift:67`
(`testSeekLaunchFailureReportsCouldNotLaunch`) calls the internal `seek` directly with a
nonexistent ffmpeg path. Input: a path that cannot be exec'd. A real `frames(of:)` run cannot reach
that catch with a missing path, because the executable guard at
`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:100` throws first. The catch fires only when
the path is executable at the guard and fails at `p.run()`, for example because it is deleted or
its permission changes between the two calls.

The test proves the exact message, and its doc comment says this correctly. It does not prove that
a user run reaches the branch.

### F3. The temp-base test asserts less than its comment claims (assertion strength, nit)

`Tests/CheapshotCoreTests/FFmpegExtractEdgeTests.swift:49`
(`testTempBaseThatIsAFileThrowsAndLeavesNothingBehind`) asserts only that the thrown error is not an
`FFmpegFrameSource.Failure`. Input: any unrelated error type thrown by `TempDir.init` would also
pass that assertion. The stronger assertions in the same test (ffmpeg never launched, the base file
untouched and still a regular file) carry the proof, so the error-type check is redundant rather
than wrong.

## Test coverage

| File | Tests added | What they pin |
|---|---|---|
| `Tests/CheapshotCoreTests/FFmpegErrorPathTests.swift` | `testSeekLaunchFailureReportsCouldNotLaunch` (:67), `testFramesThrowRemovesTempDir` (:80), `testCursorSkipsUndecodableFrameFile` (:109) | seek's "could not launch" message; no `cheapshot-` temp dir left when `extract` throws inside `frames()`; `Cursor.next()` skips a zero-byte frame and yields the next decodable one at its own pts |
| `Tests/CheapshotCoreTests/FFmpegExtractEdgeTests.swift` | `testTempBaseThatIsAFileThrowsAndLeavesNothingBehind` (:49), `testInvalidUTF8StdoutParsesNoTimes` (:72), `testNoiseStdoutLineWithoutPtsIsSkipped` (:96), `testNoJPEGFilesGivesEmptyResultAndNoWarning` (:121), `testNonZeroExitWithEmptyStderr` (:142) | a temp base that is a regular file throws the file system error and launches nothing; an invalid UTF-8 byte drops the whole stdout buffer and the frame takes its index with a warning; `lavfi.scene_score=` noise lines are skipped and the surrounding pts lines are kept; zero `.jpg` files give an empty result and no warning; exit 3 with empty stderr gives exactly `"ffmpeg exited 3\n"` |
| `Tests/CheapshotCoreTests/FFmpegSeekEmptyTests.swift` | `testEmptyTimesYieldsNoFramesAndRemovesTempDir` (:63), `testEveryTimePastTheEndYieldsNoFramesAndRemovesTempDir` (:82) | `times: []` yields nothing and removes the temp dir without running ffmpeg; a past-the-end seek runs with `-ss 99.000`, is dropped, yields nothing and removes the temp dir |
| `Tests/CheapshotCoreTests/VideoTranscriberGapTests.swift` | `testMaxFramesIsPassedThroughToTheFrameSource` (:41), `testAnEmptyFrameStreamReturnsAnEmptyTranscriptWithoutThrowing` (:54), `testSimilarityOfTwoDisjointNonEmptySetsIsZero` (:74) | the transcriber forwards each `maxFrames` value unchanged; an empty stream returns an empty transcript and never calls OCR; two disjoint non-empty token sets score 0 |
| `Tests/CheapshotCoreTests/TextFileEdgeTests.swift` | `testMissingTextFileThrowsUnreadableText` (:19), `testDirectoryUnderATextNameIsUnreadableText` (:32), `testEmptyTextFileReadsAsEmptyText` (:45) | a missing path and a directory under a `.txt` name both throw `unreadableText` through `readTextFile` and `read(path:)`; a zero-byte file reads as empty text under raw and redaction, with an empty report and the empty string's token count (1) |
| `Tests/CheapshotCoreTests/PipelineHelperEdgeTests.swift` | `testPlaceholderNamesIsEmptyForRaw` (:10), `testPiecesKeepsAnUnclosedBracketLiteral` (:17), `testOverlapsHalfRefusesAZeroAreaIntersection` (:30) | `placeholderNames(.raw)` is empty; an unclosed bracket keeps the rest of the line literal and claims no token, with a known name in the case; a zero-area intersection is refused while a positive-area control overlaps |
| `Tests/CheapshotCoreTests/ImageHelperEdgeTests.swift` | `testPixelSizeOfUnreadableDataIsNil` (:16), `testNonFiniteQualityUsesTheDefault` (:22), `testFailureDescriptionsNameTheFormat` (:31) | `ImageLoader.pixelSize(data:)` is nil for junk bytes; NaN, positive infinity and negative infinity all clamp to `RedactDefaults.quality`; the unsupported-format and encode failure descriptions are exact |
| `Tests/CheapshotCoreTests/OCRRegionFailureTests.swift` | `testABandRectPastTheImageHeightFailsTheRead` (:19), `testARunRegionThatCannotBeCutFailsTheRead` (:38), `testWidthsThatUnderflowToZeroCellsAreNoEvidence` (:56) | a clipped band throws "could not cut the band" without a timeout or spent budget; a region outside the image throws "could not cut a run region" before the spent budget is asked; three zero cells give nil, with a nonzero-subnormal control that is still evidence |

No existing test file or expected output changed: the commit is 8 new files and 0 deletions, so
GoldenTests, CookieChainTests, RedactorTests and the Mask tests keep the expectations main has.

Branches the commit aims at that no test covers:

- `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:149`, the `try?` fallback when
  `contentsOfDirectory` fails (video item 7, second half; see F1).
- Video item 4, `findFFmpeg` returning nil (`FFmpegFrameSource.swift:90-91`, `:100-102`), is not
  claimed by this commit and stays open.
- Video item 12, `stamp(-1)` (`VideoTranscriber.swift:87-90`), is not claimed and still yields
  `"00:-1"`.
- Video item 13, the dead `?? "unknown"` (`VideoTranscriber.swift:70`), is not claimed; the gap
  document recommends noting it, not testing it.
- Video item 16, an uppercase `.JPG` being dropped (`FFmpegFrameSource.swift:150`), is not claimed
  and stays open.

## Verdict

Keep. The commit adds focused, synthetic tests for the failure and cleanup paths the gap documents
named, with exact assertions and positive controls, and the eight classes run green (25 tests, 0
failures). No production code changed, so there is no redaction or masking regression to check
against main. The only incomplete item it claims is video item 7, where the listing-failure
fallback remains untested; items 4, 12, 13 and 16 remain open by design. No follow-up change is
required for the commit itself.
