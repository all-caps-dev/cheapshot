# Test gaps: OCR, VisionGate and WarmUp (CHE-584, advisory)

Read-only analysis. No test was written in this change. The three source files and every test
that touches OCR, Banding, Retry or Warm were read in full, then each branch and error path in
the sources was matched against the tests that reach it.

Sources in scope:

- `Sources/CheapshotCore/OCR/OCR.swift`
- `Sources/CheapshotCore/OCR/VisionGate.swift` (includes `ReadBudget`)
- `Sources/CheapshotCore/OCR/WarmUp.swift`

Test files read: `OCRBandingTests`, `OCRBandingMeasurementTests`, `OCRRetryTests`,
`OCRRetryDifferentialTests`, `OCRBandingTests` fixtures (`BandingFixtures`), `OCRGeometryTests`,
`OCRCallerPinTests`, `ReadBudgetTests`, `ReadBudgetEnvironmentTests`, `VisionGateTests`,
`WarmUpTests`, `BandsTextPathTests`, `PipelineBandsGuardTests`, `Frozen/ShouldRetryMain5B1767C`,
`Frozen/OCRRetryMain2B15CBE`, and in `Tests/CheapshotCLITests` the `WarmTests` and `VisionWarmUp`
files.

## Summary

Scope: current tree origin/main e5a2ec19. The doc was built on 6f0ac742; the review rechecked
every line number, gap and covered path against e5a2ec19, which adds `OCR.userReadBudget` and the
`CHEAPSHOT_READ_BUDGET` path in `ReadBudget` (#231) and moves most of `OCR.swift` down 22 lines.
No test was run for this report.

The read, retry, band and budget logic is well covered. The differential suites
(`OCRRetryDifferentialTests` against the two frozen oracles) check the retry decision and the
blank-gate refusal against main over exhaustive small grids, and the stub seams (`OCR.checked`,
`OCR.readBands`, `OCR.bounded`, `VisionGate.run`) let the retry, band and budget policy run
without Vision.

The gaps are concentrated in four places:

- defensive guards around CoreGraphics crops and Vision plumbing that no test forces to fail
  (`CGImage.cropping`, `VNImageRequestHandler.perform`, a failed fast request, a failed
  `CGContext`);
- the monospace re-read in `OCR.recognizeLayout`, whose skip and fallback branches only live
  Vision can reach today;
- one timing race inside `VisionGate.run` that no test can drive deterministically;
- one guard reachable only with subnormal widths (G10) and one argument (`OCR.perform`'s explicit
  `deadline`) that production callers never pass.

Thirteen branches or error paths are listed in Gaps. None of them drops a read line or lets a
read pass that should fail: each one throws an `OCR.Failure`, returns nil, 0 or an empty value
the caller already handles, or skips with `continue`. Two kinds are not neutral, though. G2, G3
and G4 keep the language-corrected first-pass lines of a monospace run, the text the uncorrected
re-read exists to replace so hashes and tokens are not "corrected" into words
(`OCR.swift:155-157`), so they can change what the redactor sees. G7 and G8 return a flat-colour
share of 0, which makes any image look like a photo to `isScreenshotLike` and so to the retry
decision. All of them are rare or defensive, so the gap is mainly in coverage. The one most worth
a test is G3: the count guard is what keeps every run range valid for `Layout.render`.

A note on what "untested" means here. Some branches are reached only through live Vision on the
banding fixtures (for example the monospace region re-read in `OCR.recognizeLayout`). Those runs
are real, but they assert coverage of rows, not the branch itself, and a change to the region
math would not be caught. The Gaps table lists the branches that no test drives deliberately; a
few are reachable only with a seam or a crafted fixture.

## Covered paths

| Area | Branches covered | Tests |
|---|---|---|
| Retry decision (`OCR.shouldRetry`) | empty pass, cold pass, screenshot-like gate, short count, probe under `minProbeLines`, probe throwing | `OCRRetryDifferentialTests` (exhaustive grid against `Frozen/OCRRetryMain2B15CBE`, and `needsRetry` against `Frozen/ShouldRetryMain5B1767C`), `OCRRetryTests` |
| Thin trigger (`OCR.needsRetry`, `ReadCoverage.isThin`) | thin first pass, thin retry, coverage vs count, banded whole-request trigger, empty banded pass | `OCRRetryTests`, `OCRRetryDifferentialTests` (`testMainRetryingImpliesTheThinTriggerRetries`, `testMainRetryingOnTheWholeRequestImpliesTheBandedReadRetries`) |
| Checked read policy (`OCR.checked`) | one retry bound, retry that throws, timed-out retry, out-of-budget retry, failed probe re-probe, probe that fails twice, pass kept by coverage, tie by count | `OCRRetryTests`, `VisionGateTests` (tests 9 and 10), `ReadBudgetTests` (`testABudgetSpentInTheRetryFailsTheReadInsteadOfKeepingTheFirstAnswer`) |
| Pass kept (`OCR.keep`) | coverage winner, line-count winner, first-pass tie, probe under `minProbe` | `OCRRetryTests` (`testACompleteRetryWithFewerMergedLinesWins`, `testAThinRetryWithMoreFragmentedLinesKeepsACompleteFirstPass`, `testATieOnCoverageGoesToTheLongerPassThenTheFirst`, `testAProbeBelowMinProbeLeavesTheChoiceToTheLineCount`) |
| Banded read (`OCR.readBands`) | band failure fails the read, full-width crop and box offset, merge rule 5 at floor 0 and 0.3, unread boxes kept out of the merge | `ReadBudgetTests` (`testABandFailureFailsTheRead`, `testBandsAreFullWidthCropsMovedBackIntoTheImage`, `testACutFragmentIsDroppedAtTheFloorAndKeptAtZero`), `OCRGeometryTests` (`testABandedReadKeepsUnreadBoxesOutOfTheMerge`), `BandsTextPathTests` |
| Band limit | over `Bands.maxBands` refused before any request | `ReadBudgetTests` (`testOverMaxBandsIsRefusedBeforeAnyRequest`) |
| Read budget (`OCR.bounded`, `ReadBudget`) | spent budget before start, deadline cut to remaining, answer landing after the budget, ordinary timeout with budget left, probe spend, retry spend, `deadline(for:)` both branches | `ReadBudgetTests`, `WarmUpTests` (`testAUserReadKeepsTheShortBudgetAndRequestDeadline`) |
| Budget environment (`OCR.userReadBudget`, `ReadBudget.init`) | unset, in range, out of range, non-number and non-finite values ignored, a raised total raises a nil request deadline, a named request deadline kept, explicit totals ignore the environment, the hook unsets the variable | `ReadBudgetEnvironmentTests` |
| Probe plumbing | `fastBoxes` out-of-budget rethrow, probe boxes on every read | `ReadBudgetTests` (`testEveryReadEntryPointTakesTheBudget`), `OCRRetryTests` (`testWarmCompletePassRunsOnceAndProbesOnce`) |
| Screenshot heuristic | flat UI image, noise image, under 200 px, strip and terminal-over-wallpaper | `OCRRetryTests` (`testUIShapedImageIsScreenshotLike`, `testNoisyImageIsNotScreenshotLike`, `testSmallImageIsNeverScreenshotLike`, `testColdEmptyReadOfANonScreenshotFixtureIsRetried`) |
| Observation mapping | no-candidate box at confidence 0, floor above 0, region of interest, non-finite box, unread kept out of text output | `OCRGeometryTests` (`testNoCandidateIsAnEmptyLineAtConfidenceZero`, `testNoCandidateIsDroppedAtAFloorAboveZero`, `testACandidateKeepsItsTextConfidenceAndFloor`, `testUnreadLinesStayOutOfTheTextOutput`) |
| Cell statistics | median and variation, filters for short, wide, zero, NaN and infinite widths, under three words | `OCRGeometryTests` (`testCellStatisticsMedianAndVariation`, `testCellStatisticsPerfectlyFixedWidthHasZeroVariation`, `testCellStatisticsFilters`) |
| VisionGate | value returned, body error rethrown, timeout cancelled, request abandoned after grace, stuck gate refuses at once, separate gates, `perform` through a stuck gate, stuck count clears; since CHE-815: one abandon does not refuse, an answer in time resets the run, two abandons in a row refuse, the cap of four live abandons refuses, returned abandons let the gate accept again, a run ends when its own requests return while an older one is out | `VisionGateTests` (tests 1 to 7, 5b to 5f) |
| Region re-read error policy | ordinary failure keeps first-pass lines, timeout rethrown | `VisionGateTests` (test 8) |
| WarmUp | warm budget for read and request, built-in image bytes match the plugin PNG, no-lines failure, read throw, budget inside the pid stale limit, real CLI run | `WarmUpTests`, `WarmTests` |
| Caller pinning | every `OCR.recognize*` caller and its banding | `OCRCallerPinTests` |

## Gaps

One row per untested branch or error path. Line numbers are from the current tree, origin/main
e5a2ec19 (rechecked in the review; at the build base 6f0ac742 the `OCR.swift` lines were 22
lower).

| # | Branch or error path | Source | Why no test reaches it | Nearest existing test file |
|---|---|---|---|---|
| G1 | `readBands` crop guard: a band rect that `CGImage.cropping` cannot cut, or that comes back the wrong size, throws `Failure("vision: could not cut the band at y = ...")` | `Sources/CheapshotCore/OCR/OCR.swift:129` | Every test passes `tops` from `Bands.plan`, which keep each 512 px band inside the image, so the guard's else never runs. A `top` within 512 px of the bottom reaches it today: the crop comes back clipped and fails the height check | `Tests/CheapshotCoreTests/ReadBudgetTests.swift` |
| G2 | `recognizeLayout` empty-region guard: a monospace run whose padded box is empty after clamping to the image is skipped with `continue` | `Sources/CheapshotCore/OCR/OCR.swift:180` | Fixtures only produce runs inside the image, and the run detection is inside `recognizeLayout` with no stub seam | `Tests/CheapshotCoreTests/OCRBandingTests.swift` |
| G3 | `recognizeLayout` short-replacement fallback: a region re-read that returns a different line count keeps the first-pass lines (`continue`) | `Sources/CheapshotCore/OCR/OCR.swift:196` | The count mismatch needs live Vision to merge or split rows in a crop. `VisionGateTests` test 8 covers `regionLines` returning nil, but not the count guard | `Tests/CheapshotCoreTests/OCRBandingTests.swift` |
| G4 | `regionRead` crop guard: an empty region or failed crop throws `Failure("vision: could not cut a run region")` | `Sources/CheapshotCore/OCR/OCR.swift:206` | `recognizeLayout` passes a region already clamped to the image and non-empty, and no test calls `regionRead` directly. Reached in a read, the failure is not timed out, so `regionLines` turns it into nil and the run keeps its first-pass lines | `Tests/CheapshotCoreTests/OCRBandingTests.swift` |
| G5 | `performUnbounded` handler error: `VNImageRequestHandler.perform` throwing becomes `Failure("vision: <localizedDescription>")` | `Sources/CheapshotCore/OCR/OCR.swift:464` | `VisionGateTests` test 7 stops at a stuck gate and `ReadBudgetTests` stops at a spent budget, both before the handler runs; no test makes the handler itself throw | `Tests/CheapshotCoreTests/VisionGateTests.swift` |
| G6 | `fastLines` ordinary failure: any non-budget error from the fast request (a plain timeout included) returns nil, which is the failed-probe path | `Sources/CheapshotCore/OCR/OCR.swift:390` | Probe-failure tests stub the probe closure to return nil; `ReadBudgetTests` covers only the `outOfBudget` rethrow. Reachable today with a `ReadBudget` whose `requestDeadline` is tiny, so the request times out with budget left | `Tests/CheapshotCoreTests/OCRRetryTests.swift` |
| G7 | `flatColorShare` context guard: `CGContext` creation failure returns 0 (any image then reads as not screenshot-like) | `Sources/CheapshotCore/OCR/OCR.swift:404` | The context parameters are fixed, so creation does not fail in practice; the guard is defensive | `Tests/CheapshotCoreTests/OCRRetryTests.swift` |
| G8 | `flatColorShare` data guard: a nil context buffer returns 0 | `Sources/CheapshotCore/OCR/OCR.swift:409` | Same as G7, the buffer is always present | `Tests/CheapshotCoreTests/OCRRetryTests.swift` |
| G9 | `wordCells` word-box failure: a word range that `VNRecognizedText.boundingBox(for:)` cannot resolve is skipped | `Sources/CheapshotCore/OCR/OCR.swift:534` | `wordCells` takes a live `VNRecognizedText` with no seam; `OCRGeometryTests` tests only the pure `cellStatistics` half | `Tests/CheapshotCoreTests/OCRGeometryTests.swift` |
| G10 | `cellStatistics` non-positive mean guard: `guard mean > 0 else { return nil }` | `Sources/CheapshotCore/OCR/OCR.swift:560` | Not reachable from Vision boxes in practice, but not unreachable: a subnormal width such as `CGFloat.leastNonzeroMagnitude` over 3 characters passes every filter (finite, greater than 0) and its cell underflows to 0, so three such words give a mean of 0 and the guard returns nil instead of a NaN variation. No test passes such widths | `Tests/CheapshotCoreTests/OCRGeometryTests.swift` |
| G11 | `OCR.perform` explicit deadline: a non-nil `deadline` argument forwarded to the gate | `Sources/CheapshotCore/OCR/OCR.swift:427` | No production caller passes `deadline:` (the call sites at `OCR.swift:152`, `194` and `388` use the nil default). The non-nil branch of `ReadBudget.deadline(for:)` itself is covered by a direct call in `WarmUpTests`; only `perform`'s forwarding is untested | `Tests/CheapshotCoreTests/WarmUpTests.swift` |
| G12 | `VisionGate.run` finished-between-wait-and-lock race: a result stored after the grace wait expires but before the lock is taken throws the "stopped when cancelled" failure and does not mark the request stuck | `Sources/CheapshotCore/OCR/VisionGate.swift:76` | The race window is a few instructions; no test forces it | `Tests/CheapshotCoreTests/VisionGateTests.swift` |
| G13 | `WarmUp.run` decode failure: `ImageLoader.load(data: png)` returning nil throws `Failure("warm-up: the built-in image did not decode")` | `Sources/CheapshotCore/OCR/WarmUp.swift:36` | The constant PNG always decodes, and `WarmUp.run(read:)` loads it before the stub read runs, so no test can replace it | `Tests/CheapshotCoreTests/WarmUpTests.swift` |

## Suggested tests

One test name and one assertion per gap. Where a gap needs a seam that does not exist yet, the
suggestion says so; the seam can be a small extraction (for example passing the image data into
`WarmUp.run`) rather than a new public API. G1, G4, G10 and G11 need no new seam.

- G1 `ReadBudgetTests.testABandRectPastTheImageHeightFailsTheRead`: call `OCR.readBands` with a
  `tops` array whose first entry is `image.height - 10` on a `3 * Bands.height` image and assert
  it throws an `OCR.Failure` whose message contains "could not cut the band".
- G2 `OCRBandingTests.testARunWhoseRegionFallsOutsideTheImageIsSkipped`: with a stub first pass
  (extract the run-region clamp into a helper), give a run box entirely outside the image and
  assert `recognizeLayout` returns the first-pass lines unchanged instead of throwing.
- G3 `OCRBandingTests.testAShortRegionReplacementKeepsTheFirstPassLines`: with a seam on the
  re-read attempt (today `recognizeLayout` builds it inline) that returns fewer lines than the
  run, assert the output lines equal the first-pass lines for that run and no text is dropped.
- G4 `ReadBudgetTests.testARunRegionThatCannotBeCutFailsTheRead`: call `OCR.regionRead` directly
  with a region entirely outside a tiny image and assert it throws `OCR.Failure` with "could not
  cut a run region". No request starts, so no Vision runs.
- G5 `VisionGateTests.testAVisionHandlerFailureBecomesAFailure`: with a handler seam that throws
  (no known image makes `VNImageRequestHandler.perform` throw), assert the thrown `OCR.Failure`
  message starts with "vision: " and `timedOut` is false.
- G6 `OCRBandingTests.testATimedOutFastRequestIsANilProbe`: call `OCR.fastLines` on a tiny image
  with `ReadBudget(total: 100, requestDeadline: 1e-4)` and a fresh `VisionGate()`, and assert it
  returns nil rather than throwing. `fastLines` has no gate parameter today and always runs through
  `VisionGate.shared` (`Sources/CheapshotCore/OCR/OCR.swift:382-388`), so this needs a small seam
  that passes a gate through to `perform` (which already takes one, `:427`). Timing out the shared
  gate could leave it marked stuck and fail later live reads in the same process, the hazard G11
  avoids with its own gate. It starts one real Vision request, so it runs under the Vision lock.
- G7 `OCRRetryTests.testFlatColorShareIsZeroWhenTheContextCannotBeMade`: with a context-creation
  seam, assert `OCR.flatColorShare` returns 0 and `OCR.isScreenshotLike` is false.
- G8 `OCRRetryTests.testFlatColorShareIsZeroWhenTheBufferIsMissing`: with a nil-buffer seam,
  assert `OCR.flatColorShare` returns 0.
- G9 `OCRGeometryTests.testWordCellsSkipsAWordVisionCannotBox`: with a `VNRecognizedText` stub
  seam, give one word whose `boundingBox(for:)` returns nil and assert the returned cell width is
  the median of the remaining words only.
- G10 `OCRGeometryTests.testWidthsThatUnderflowToZeroCellsAreNoEvidence`: assert
  `OCR.cellStatistics(words: Array(repeating: (width: CGFloat.leastNonzeroMagnitude, count: 3), count: 3), lineWidth: 200)`
  is nil (without the guard the variation would be 0 / 0, a NaN).
- G11 `OCRBandingTests.testPerformPassesAnExplicitDeadlineToTheGate`: call `OCR.perform` on a
  tiny image with `deadline: 1e-4`, a fresh `VisionGate()` and `ReadBudget(environment: [:])`, and
  assert the thrown `OCR.Failure` is `timedOut`, not `outOfBudget`, with a message containing
  "no answer after 0.0001 s" (the gate prints the deadline with `%g`). It starts one real Vision
  request, so it runs under the Vision lock. Removing the unused parameter closes the gap too.
- G12 `VisionGateTests.testARequestThatFinishesInTheLockGapIsStillStopped`: with a seam that
  signals the worker just before the lock is taken, assert the thrown failure says "stopped when
  cancelled" and `gate.stuck` stays 0.
- G13 `WarmUpTests.testABuiltInImageThatDoesNotDecodeFails`: with a data seam on
  `WarmUp.run(data:read:)`, pass bytes that do not decode and assert the thrown `OCR.Failure`
  message contains "did not decode".
