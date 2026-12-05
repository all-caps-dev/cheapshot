# Review: PR #30, relax RedactorTests 100k-line timing cap to 2.0 s on macOS

Advisory review of merged PR #30 (squash commit `5bb4b1ca`). Nothing ships from it. No source or test file was changed; the commit only edited `Tests/CheapshotCoreTests/RedactorTests.swift` (7 insertions, 4 deletions). Citations to the commit are `Tests/CheapshotCoreTests/RedactorTests.swift:<line>` at `5bb4b1ca`; citations to the current tree are `Tests/CheapshotPortableTests/RedactorTests.swift:<line>` (the file was renamed at the CheapshotPortable split, PR #23, squashed in `6d116085`), with the current tree at cb45f325.

## Summary

PR #30 relaxed the 100,000-character timing cap in `testBuiltinsFinishFastOnHundredThousandCharacterLines` from 1.0 s to 2.0 s on macOS and devices (the `#else` branch), keeping 3.0 s on the iOS Simulator. The stated motivation is runner noise: the test failed on macos-latest at 1.06 s, 1.15 s and 1.007 s against the old 1.0 s limit, and the comment now says so (`Tests/CheapshotCoreTests/RedactorTests.swift:224-229` at `5bb4b1ca`). The comment also keeps the F3 runaway claim: the shapes from the post-merge F3 review were quadratic (10 to 16 s at 100,000 characters), so 2.0 s still catches a runaway (`5bb4b1ca:167`, `5bb4b1ca:224`).

Focus answer: yes, the relaxed cap still catches a scaling regression on macOS and devices, but only a dramatic one. The cap is per shape on a 100,000-character line, correctness is guarded by an independent liveness check (`hasSuffix("\npassword=[SECRET]")`, `5bb4b1ca:240`), and a F3-class regression at 10 to 16 s is still ~5 to 8x above the 2.0 s cap. A mild regression (a healthy 0.5 s shape growing to 1.5 s, three times slower) passes silently. The cap also leaves macOS and devices on a wall-clock assertion that the PR itself shows is noisy. The shape list has grown since the commit was made: 83 `String(repeating:` calls in the 100k shapes block today (`Tests/CheapshotPortableTests/RedactorTests.swift:193-296`) against 58 at `5bb4b1ca`.

Later the same test changed underneath PR #30. PR #23 (`6d116085`, the same day) moved the test into `Tests/CheapshotPortableTests/RedactorTests.swift` and added a Windows 20.0 s branch (`Tests/CheapshotPortableTests/RedactorTests.swift:314-320`). CHE-129 (`6a1a96d3`) then removed the iOS Simulator wall-clock limit entirely (`:314-315`, `let limit: Double? = nil`). The 2.0 s cap is now the only tight wall-clock limit on this test, and the Simulator and Windows have no tight cap.

## Correctness risks

### 1. The relaxed cap is still a wall-clock assertion on a noisy runner

The PR exists because macos-latest produced 1.06 s, 1.15 s and 1.007 s against a 1.0 s limit (`5bb4b1ca:227-229`; current comment `:302-313`). 2.0 s is about 1.7 to 2.0x the observed worst failures. The failure history gives no bound on the spread of a healthy run, so the same noise that tripped 1.0 s can plausibly trip 2.0 s on a loaded runner. This is the weakness of the whole approach: the cap must simultaneously stay below every real regression (F3: 10 to 16 s) and stay above every healthy run (worst observed: 1.15 s). Both bounds hold with room today, but the honest spread of a healthy run is known only for the runs that failed, and the 2.0 s choice is a judgment, not a measurement.

### 2. Mild scaling regressions are invisible

The cap is per shape, and it only fails above the limit. The F3 comparison is favorable (10 to 16 s against 2.0 s, `5bb4b1ca:167`), but the cap catches a shape only once it passes 2.0 s; with no recorded healthy time for the slowest shape, how large a slowdown that takes is unknown. Nothing else in the test bounds how fast a healthy run is: there is no floor on elapsed time and no trend tracking. The `slowest 100k shape` print (`:331`) is informational only, and the test does not assert it. Note the shape list also grew since the commit: 58 `String(repeating:` calls in the 100k shapes block at `5bb4b1ca`, 83 today (`Tests/CheapshotPortableTests/RedactorTests.swift:193-296`). The 2.0 s cap was validated on the pre-growth set; every macOS CI run checks each new shape against 2.0 s, but no run records the margin.

### 3. The `#else` branch at the commit covers devices, which are not CI-tested

At `5bb4b1ca` the condition was only `#if targetEnvironment(simulator)` vs `#else`, so the 2.0 s cap covered macOS and iOS devices (and any other non-simulator platform, since no Windows branch existed yet). The later Windows branch (PR #23, `Tests/CheapshotPortableTests/RedactorTests.swift:314-320`) confirmed the split, but iOS devices are not exercised by the macos-latest CI jobs (`.github/workflows/ci.yml` runs test-core, test-slow-banding and test-slow-mask on macos-latest or the mini, never a device). A device is a real machine running a real CPU; whether 2.0 s fits there is an assumption the commit never measured. The F3 measurement (10 to 16 s) was presumably a Mac run, not a device run.

### 4. The liveness check is not a timing check, and the Simulator loses the timing check entirely

The liveness check (`out.hasSuffix("\npassword=[SECRET]")`, `5bb4b1ca:240`; current `:328`) catches a regex that gives up, but a regex that is slow yet still correct passes the liveness check. On the Simulator, CHE-129 removed the wall-clock limit (`:314-315`), so nothing anywhere catches a slow-but-correct regression on iOS: the shapes still run and the liveness check still runs (`:328`), but the 6-11 s runs CHE-129 measured pass silently. The macOS and Windows caps are the only wall-clock catchers (`:315-320`).

## Test gaps

### 1. The 2.0 s margin is checked but never recorded for the current shape list

The 2.0 s figure is an empirical judgment from the commit ("macOS runners are noisy too: this test failed on macos-latest at 1.06 s, 1.15 s and 1.007 s against the old 1.0 s limit", `5bb4b1ca:227-229`), not a measurement of the slowest shape in the current tree, which contains many more shapes than the commit did (`:193-296`). Every macOS run checks each shape against the cap, but the margin to the slowest shape is not recorded anywhere; no recorded numbers justify keeping 2.0 s for the new shapes.

### 2. No CI artifact or log of per-shape elapsed times

The slowest-shape print (`:331`) goes to XCTest output and is not asserted or archived, so over-time trends (a flaky 2.0 s cap, a healthy shape creeping toward the cap) are invisible to CI except as binary pass/fail. A timing log that CI keeps, or a floor test, would surface creep before it becomes a red suite.

## Follow-ups

1. Re-measure the slowest 100k shapes on the current tree and update the 2.0 s cap and its comment with a number that is an order of magnitude below the F3-class runaway and an order of magnitude above the observed healthy spread. The commit's own comment (`5bb4b1ca:227-229`) is the honest source for the noise floor; the current tree has no such number for the new shapes.
2. Consider a small trend log of per-shape elapsed times that CI keeps (gap 2), or at least assert the slowest shape stays within a recorded band.
3. Decide what the Simulator's lack of any wall-clock limit means for catching scaling regressions (`:314-315`): either accept that liveness-only is the signal there (matching CHE-129's rationale) or add a generous ceiling that still fails on a runaway.

## Verdict

sound with follow-ups.

The 2.0 s cap does still catch a F3-class scaling regression (F3 shapes took 10 to 16 s against a 2.0 s cap at the commit, and the liveness check remains a correctness guard). It is not, however, a tight or measured cap: the margin is an empirical judgment from the pre-growth shape list, the same noise that motivated it can still trip it, mild (2-3x) regressions pass silently, and the iOS Simulator and Windows carry no tight cap. None of these are blocking defects in the merged PR, and nothing ships from this review; they are follow-ups for the test's next maintenance pass.
