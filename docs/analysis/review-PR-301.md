# Review: PR #301, test: pin the JPEG scan walk and exit branches with no test (CHE-763)

Advisory review of merged PR #301, commit 530b1466. Read-only: no file outside this doc changed. The commit adds two test files, a test floor file, and an analysis doc. No production code changed.

## Summary

The commit closes 20 of the 38 test gaps ranked in `docs/analysis/test-gaps-jpeg-exit.md` with 17 new tests. `Tests/CheapshotPortableTests/JPEGScanVerifierGapTests.swift` holds 11 Foundation-only tests for hand-built JPEG files, with the floor `scripts/test-floors/redact-portable/JPEGScanVerifierGapTests` set to 11. `Tests/CheapshotCoreTests/JPEGExitGapTests.swift` holds 6 macOS tests for the canvas and candidate gates in `JPEGExit.sealed`. The analysis doc names the source branch each test closes and leaves the 18 defensive branches documented rather than tested.

I ran `swift build`, then `swift test --filter JPEGScanVerifierGapTests` (11 tests, 0 failures) and `swift test --filter JPEGExitGapTests` (6 tests, 0 failures) on this Mac. The tests pin the refusal kinds and offsets they claim, and the analysis doc's source line references match the sources at 530b1466. The doc cites base 53c6b83, an ancestor of the merge commit; the two source files are unchanged between the two trees, so its line numbers hold at 530b1466.

One low-severity finding: if CoreGraphics ever drops the inverted decode array, one test fails three assertions at once instead of one clear message.

## Findings

1. `Tests/CheapshotCoreTests/JPEGExitGapTests.swift:93`, `:95` and `:97`. `testPremultipliedCanvasWithADecodeArrayIsRefused` builds a canvas with an inverted decode array, asserts `XCTAssertNotNil(inverted.decode)` at :93 and `XCTAssertFalse(JPEGExit.holdsLegalPremultipliedColour(inverted))` at :95, then asserts `sealed` refuses it as `jpeg:premultiplied` at :97. If a macOS release normalizes the inverted array to nil, as the comment at :88-89 says CoreGraphics already does for the identity array, the canvas becomes legal opaque white (every stored byte is 0xFF), `holdsLegalPremultipliedColour` returns true, and `sealed` accepts it. All three assertions then fail, because XCTest continues after the first. The exit is still fail-closed: accepting a canvas whose decode array was dropped is correct because the stored bytes are legal. The identity half (:101-105) guards the opposite drift (CoreGraphics keeping an identity array) and pins CoreGraphics, not the exit (:99-100). The inverted half is the only test of the decode-array condition at `JPEGExit.swift:130`, so it should not skip: it should stop after :93 with one `XCTFail` that names the lost branch, instead of three cascading failures. State that triggers it: a macOS release that drops an inverted decode array instead of keeping it.

No other finding. Every new test passed on this machine, and every refusal kind and offset the tests assert matched the verifier's and the exit's behavior.

## Test coverage

The commit adds:

- `Tests/CheapshotPortableTests/JPEGScanVerifierGapTests.swift`: `testFrameWithZeroWidthOrHeightIsRefused` (:112), `testHuffmanTableWithNoCodesIsRefused` (:121), `testScanNamingAnUndefinedDCTableIsRefused` (:129), `testInterleaved420FrameDecodesEachComponentWithItsOwnTables` (:142), `testLongCodeBlockEndingOnAByteEdgeWithNoRestartMarkerIsRefused` (:169), `testCodeCutShortByAMarkerIsRefused` (:194), `testFillByteBeforeTheLastMCUIsRefused` (:213), `testACRunPastCoefficient63IsRefused` (:223), `testRestartMarkerIndexWrapsAfterD7` (:240), `testOtherMarkerWhereARestartIsDueIsRefused` (:255), `testSegmentAfterTheScanIsRefused` (:269). Floor: 11.
- `Tests/CheapshotCoreTests/JPEGExitGapTests.swift`: `testRefusalDescriptionNamesOnlyTheKind` (:35), `testRefusalsComeInTheDocumentedOrder` (:45), `testCanvasSideAboveTheJPEGFrameLimitIsRefused` (:69), `testPremultipliedCanvasWithADecodeArrayIsRefused` (:90), `testSkipLayoutsIgnoreTheirFourthByte` (:112), `testProgressiveCandidateIsRefusedAtTheScanWalk` (:132).
- `docs/analysis/test-gaps-jpeg-exit.md`: the analysis that ranks the gaps and names the test that closes each.

Branches the new tests cover, at 530b1466: `JPEGScanVerifier.swift:176` (zero frame size), `:220` (Huffman table with no codes), `:305` (fill byte before the last MCU), `:320` and `:326` (codes cut by a marker on both decode paths), `:328-331` (long code on the slow path), `:374` (missing DC table), `:396` (per-component tables in an interleaved scan), `:408` (restart due on a byte edge with data), `:412` (restart index wrap), `:413` (another marker in a restart slot), `:431` (data after the last MCU on a byte edge), `:437` (a segment after the scan), `:462` (AC run past coefficient 63); `JPEGExit.swift:33` (the refusal text), `:51-56` (the order of the checks), `:58-59` (a progressive candidate at the scan walk), `:89` (the 65535 frame limit), `:117` (skip layouts ignore their fourth byte), `:130` (a decode array on a premultiplied canvas).

Changed branches no test covers: the commit changes no production code, so no source branch is changed. The 18 defensive branches the analysis doc leaves open (its rows 21 to 38) still have no direct test. In `JPEGScanVerifier.swift`: `:185`, `:189`, `:150`, `:154`, `:273` and the Ss/Se/Ah/Al conditions of the guard at `:362-363`, which the scrubber's check makes unreachable; and `:303` and `:335`, which the bit reader's own rules make unreachable (every caller runs out of bits only at a marker; a canonical table fails at `:333` first). In `JPEGExit.swift`: `:57`, `:60`, `:63`, `:90`, `:120`, `:128`, `:130` (the missing provider or data half; the decode-array half is covered above), `:132`, `:156` and `:161`, each unreachable or near-unreachable today. The mutation fuzz at `JPEGExitTests.swift:613` drives many of them at random, but it asserts only that the exit is never looser than the old gates.

## Verdict

Keep the commit. It adds 17 passing tests that pin 20 gap rows, and it documents the 18 defensive rows it leaves untested. The one finding is a test-clarity note, not a production defect: the inverted decode-array half should stop with one clear failure when CoreGraphics drops the array. No production change is needed.
