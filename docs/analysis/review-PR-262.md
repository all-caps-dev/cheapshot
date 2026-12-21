# Review: PR #262 (a1d4c460): ledger, layout and bands edge-case tests in CheapshotPortable

Advisory review of merged PR #262, squash commit a1d4c4606271ac8fa911187b3a990b43dabeaeb7 on
main. Read only; no file outside this doc was changed. Line numbers for the new tests and for the
tested source are from that commit (`git show a1d4c460:<path>`). One later commit changed
`Tests/CheapshotPortableTests/LedgerContractPinTests.swift:25`, which now pins five `viaValues`
after the `auto_ocr` addition in PR #282; the reviewed commit pins four. ReadCoverage.swift and
LedgerMigration.swift were unchanged between the commit and origin/main 53c6b837, the base when this
review was written; Bands.swift and Layout.swift have changed since. Ledger.swift changed after the commit, so its citations below are the
commit's lines. The full test suite was not run, per the repo rule; the seven new suites were run
filtered.

## Summary

The commit adds tests only: 25 test methods across six files in Tests/CheapshotPortableTests and
one in Tests/CheapshotCoreTests, plus two windows-core floor files. It changes no production
source and no existing test: 9 files, 513 insertions, no deletions. It closes the gap items its
message names: ledger read and append failures (CHE-671), ledger migration failures (CHE-672),
ledger contract pins (CHE-673), Layout explicit-run edges (CHE-674), Layout ordering and fallback
arms (CHE-675), ReadCoverage edges (CHE-676), and Bands edge inputs (CHE-706).

The review fixes are visible in the shipped shape. From the Neon review: the `1..<99` and
start-in-range-end-past runs (LayoutExplicitRunTests.swift:19, :29), the root skip
(LedgerMigrationFailureTests.swift:50, :76, :108) and the narrowed zero-cell message
(LayoutRenderFallbackTests.swift:71). From the Claude bot review: the 4-character zero-width case
(LayoutExplicitRunTests.swift:49). The two floor files came with the windows-core gating commit.

I ran the seven new suites filtered at this branch's base: 25 tests executed, 0 failures (22 in
CheapshotPortableTests, 3 in CheapshotCoreTests). Because the commit changes no source and no
existing expected output, the redaction and masking floors cannot move from it.

TLDR: the commit does what its message says and every new test passes; the two findings below are
test-quality issues, not behaviour regressions.

## Findings

Two findings. Both are advisory: neither makes the merged tests fail today. Each names the change
that would make a test pass when it should fail, or fail when the behaviour is still correct. No
other assertion disagrees with the source at a1d4c460.

### 1. `testRunWithNoEvidenceIsSkipped` does not isolate the length guard it claims to pin

`Tests/CheapshotPortableTests/LayoutExplicitRunTests.swift:40` builds a 3-character line, `abc`,
with a zero-width box. `Layout.cellWidth` returns nil at the length guard (Layout.swift:91) and
would return nil at the width guard (Layout.swift:93) for the same line. Lower
`Layout.minimumVotingChars` to 3, or delete the length guard, and the test stays green: the
zero-width box keeps the line from voting, `render` takes its `guard !voting.isEmpty else
{ continue }` at Layout.swift:359, and the line still comes out unfenced, which is what
LayoutExplicitRunTests.swift:42-43 assert. The comment at line 37 says "One case per nil arm of
Layout.cellWidth (Layout.swift:91 and :93)", but this fixture exercises both arms at once, so only
the outcome is pinned, not the length arm.

A 3-character line with a positive box, for example width 24, makes only the length guard return
nil; a build without that guard then fences the line and the test fails. The width arm is already
isolated by `testRunWithZeroWidthBoxIsSkipped` at LayoutExplicitRunTests.swift:49, which uses a
4-character line with a zero-width box.

### 2. `LedgerMigrationFailureTests` pins the error class, not the failure contract

`Tests/CheapshotCoreTests/LedgerMigrationFailureTests.swift:58-59` and :118-119 assert
`XCTAssertFalse(error is LedgerError)`. The first covers the listing failure
(LedgerMigration.swift:57); the second covers the read failure through `entriesSkippingUndecodable`
(Ledger.swift:370, with the `Data(contentsOf:)` call at Ledger.swift:372). Both hold today because
Foundation's error escapes unwrapped.

Wrap either error in a `LedgerError` with a cheapshot message, which is a reasonable change for the
CLI's `--migrate` error text, and both tests fail even though the behaviour they exist to protect
still holds: `migrate` threw before the marker was written and no marker exists. The marker and
file-state assertions at LedgerMigrationFailureTests.swift:61-64, :94-97 and :121-124 already carry
that contract; the error-class assertion is the brittle part, since the contract is throw, no
marker, ledger untouched, not which type the throw carries.

## Test coverage

The commit adds 7 test files and 2 floor files. It changes no production branch, so the
changed-branch question is empty in the diff; the notes after the table list branches in the tested
functions that the new tests still do not pin.

| File (commit) | Tests added | What they pin |
|---|---|---|
| Tests/CheapshotCoreTests/LedgerMigrationFailureTests.swift | testUnlistableTSVDirectoryThrowsAndWritesNoMarker (:45), testUnwritableLedgerThrowsBeforeTheMarkerIsWritten (:71), testUnreadableLedgerThrowsAndWritesNoMarker (:103) | `migrate` throws and writes no marker when the TSV directory cannot be listed, the ledger cannot be opened for append, or the ledger cannot be read |
| Tests/CheapshotPortableTests/BandsEdgeInputTests.swift | testPlanRefusesABandHeightAtOrBelowTheOverlap (:22), testPlanRefusesABandHeightAtOrAboveTheImage (:34), testMergeWithANaNBandBoxTreatsItAsCovered (:44), testMergeWithANaNWholeBoxSkipsIt (:60) | `Bands.plan`'s `bandHeight > overlap` and `imageHeight > bandHeight` refusals, and `coveredShare`'s unusable-box arms at Bands.swift:195 and :197 |
| Tests/CheapshotPortableTests/LayoutExplicitRunTests.swift | testOutOfRangeRunsAreSkippedSilently (:15), testValidRunAfterOutOfRangeRunsStillRenders (:27), testRunWithNoEvidenceIsSkipped (:38), testRunWithZeroWidthBoxIsSkipped (:48), testNonPositiveMeasuredCellFallsBackToBoxWidth (:58) | `render`'s out-of-range run guard at Layout.swift:351, the no-voter `continue` at Layout.swift:359, the zero-width guard at Layout.swift:93, and the measured-cell fallback at Layout.swift:92 |
| Tests/CheapshotPortableTests/LayoutRenderFallbackTests.swift | testReadingOrderSameRowSameLeftTieBreaksOnTop (:22), testRenderFencesAnExplicitRunWithNoVotingLines (:37), testRenderKeepsZeroCellRunFencedAtIndentZero (:60) | `readingOrder`'s final top tie-break at Layout.swift:244, `render`'s no-voter fallback at Layout.swift:358, and the NaN indent outcome at Layout.swift:376 |
| Tests/CheapshotPortableTests/LedgerContractPinTests.swift | testViaValuesArePinned (:24), testPlatformCurrentMatchesTheBuildPlatform (:30), testEmptyMarkerBlocksTheImport (:40), testSummaryPercentRealFallsBackToPercent (:52), testWindowsLocationFromABareDriveRoot (:66) | `viaValues` (four values at the commit, Ledger.swift:40), `Platform.current` (Ledger.swift:190), an empty marker counting as migrated (LedgerMigration.swift:24), the three `percentReal` fallbacks (Ledger.swift:110, :134, :158), and `windowsJoin` with a bare drive root (Ledger.swift:234, special case at :239) |
| Tests/CheapshotPortableTests/LedgerFailurePathTests.swift | testEntriesThrowsOnNonUTF8Bytes (:25), testAppendThrowsWhenTheLedgerPathIsADirectory (:39) | the strict UTF-8 read at Ledger.swift:361 and the POSIX open failure at Ledger.swift:351 |
| Tests/CheapshotPortableTests/ReadCoverageGapTests.swift | testUsableCountDropsEveryDegenerateBox (:13), testUsableDropsABoxWhoseMaxXOverflows (:26), testTouchingBoxesLeaveTheProbeUnread (:41) | `usableCount` (ReadCoverage.swift:39), the maxX/maxY overflow arm at ReadCoverage.swift:55, and the zero-area intersection outcome at ReadCoverage.swift:31 |

Branches in the tested functions that the new tests still do not pin:

1. Layout.swift:91, the length arm, for the reason in Finding 1.
2. Layout.swift:376, the `!cells.isNaN` arm: it is executed, but removing it does not change the
   result, because `max(0, NaN)` is 0 and the clamp still gives indent 0. The test says this at
   LayoutRenderFallbackTests.swift:58-59, so the outcome is pinned and the arm is not.
3. Ledger.swift:355, the POSIX short-write throw, and Ledger.swift:336 and :349, the Windows
   no-file-system-representation and short-write throws, still have no test. Test-gaps-ledger
   items 9 and 10 stay open. The new LedgerFailurePathTests reaches the Windows CreateFileW
   failure at Ledger.swift:344 on Windows only (LedgerFailurePathTests.swift:51).
4. ReadCoverage.swift:31, the zero-area intersection: the outcome is pinned, not the arm, because
   the platform's `intersection` decides which arm drops it (ReadCoverageGapTests.swift:39-40).
5. `Bands.coveredShare`'s usable-box arms stay with BandsTests; the new Bands file covers only the
   two unusable-box arms.
6. `migrateReport`'s marker-write failure at LedgerMigration.swift:106 is already covered by
   LedgerMigrationResumeTests, not by the new suite.

Floor files: scripts/test-floors/redaction/LedgerContractPinTests is 5, matching the 5 methods at
LedgerContractPinTests.swift:24, :30, :40, :52 and :66; scripts/test-floors/redaction/
LedgerFailurePathTests is 2, matching the 2 methods at LedgerFailurePathTests.swift:25 and :39.
Both suites are in CheapshotPortableTests, so scripts/check-redaction-tests.sh runs them in the
windows-core gate (its filter is built only from CheapshotPortableTests names,
scripts/check-redaction-tests.sh:16-17 at a1d4c460).

LedgerMigrationFailureTests has no floor file. scripts/check-workflows.sh:279 collects
`Ledger*Tests` only from Tests/CheapshotPortableTests, and no scripts/test-floors group carries
this suite, so deleting one of its three tests does not fail a floor. It still runs in the macOS
test job, which runs the CheapshotCoreTests target except three skipped Vision-heavy suites
(ci.yml:86 at a1d4c460).

Nit: BandsEdgeInputTests.swift:11 declares `let h = Bands.height` and never uses it, so a change to
`Bands.height` is not observed by this suite.

LedgerContractPinTests.swift:25 pins the exact four-element `viaValues` array. That is the intent:
an added value has to be noticed, and PR #282's `auto_ocr` addition did edit that line; at this
branch's base it reads five values, and the later commit added the "new values go at the end" note
to Ledger.swift.

## Verdict

Accept the commit as is. It meets its stated goal, all 25 new tests pass at this branch's base, and
it cannot narrow redaction or masking because it changes no source and no existing expected output.

Two optional follow-ups, both test edits in files this commit already owns, neither needing a
source change:

1. Give the short line a positive-width box, for example `abc` at 24 px, in
   testRunWithNoEvidenceIsSkipped so the length guard at Layout.swift:91 is isolated.
2. Replace the two `XCTAssertFalse(error is LedgerError)` assertions with the contract assertions
   already beside them (throws, no marker, ledger untouched), or accept either error class, so a
   later wrap of the Foundation error does not fail the tests.

No floor exists for LedgerMigrationFailureTests; adding one would need a floor group for the
Apple-only target, which is a separate change.

TLDR: accept as is, with two optional test-quality fixes and no source change.
