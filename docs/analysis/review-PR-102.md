# Advisory review: PR #102, slow macOS suites in their own jobs (CHE-226)

Reviewed commit: `ddf9fc109e1740d30d160981ef957a64f358995a`, "ci: run the slowest macOS suites in their own jobs (CHE-226) (#102)", 2026-12-01.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at origin/main `2f0e9d3` (the base of this review's branch). Line numbers are from `ddf9fc1` unless marked HEAD (`2f0e9d3`). Since `ddf9fc1`, #120 (`bfe564e`) added `windows-cookie-fuzz` and a `[Module]` argument to `scripts/run-slow-suite.sh`, and #121 (`5848973`) and #122 (`4ddc79f`) grew `MaskDifferentialTests` from 7 tests to 22. The ci.yml lines cited for `test-core`, the two slow jobs and `test` (41-122) are unchanged at HEAD.

The question: can a split suite be skipped or fail without failing the required check?

## Summary

PR #102 takes the two slowest macOS XCTest suites out of the gating macOS job. `OCRBandingTests` (8 tests) and `MaskDifferentialTests` (7 tests at this commit, 3 of which XCTSkip unless `CHEAPSHOT_LARGE_FUZZ=1`) move to `test-slow-banding` and `test-slow-mask` (`.github/workflows/ci.yml:83-105`). The old macOS job becomes `test-core`, which skips exactly those two suites (`.github/workflows/ci.yml:58`). `test` becomes a small Ubuntu job that needs `changes`, `test-core` and both slow jobs, runs on `always()`, and passes only through `scripts/ci-test-gate.sh` (`.github/workflows/ci.yml:112-122`). The gate fails on any result other than `success`, and counts `skipped` as passing only when the `changes` job succeeded with `code=false` (`scripts/ci-test-gate.sh:10-15`). Each slow job runs through `scripts/run-slow-suite.sh` with a floor, because `swift test --filter` exits 0 when it matches nothing (`scripts/run-slow-suite.sh:1-5, 32-35`). `scripts/check-workflows.sh` pins the job set, the skip list, the docs-only `if:` and the aggregate `needs` (`scripts/check-workflows.sh:104-129, 144-146`), and runs the gate's 19 cases (`scripts/check-workflows.sh:182`, `scripts/test-ci-test-gate.sh:17-38`).

Answer to the question: a split suite cannot fail without failing `test`, and it cannot be skipped without failing `test` except on a docs-only pull request. A failure, a timeout or a cancellation all produce a non-`success` result, which the gate rejects (`scripts/ci-test-gate.sh:14-15`). `if: always()` (`.github/workflows/ci.yml:114`) keeps `test` running when a needed job fails or is cancelled, so it reports that failure instead of a skip, as the comment at `.github/workflows/ci.yml:107-111` says. A skip is accepted only under the docs-only condition, and the slow jobs' `if:` is character for character the same as test-core's (`.github/workflows/ci.yml:45, 85, 97`), which check-workflows enforces (`scripts/check-workflows.sh:110`).

The residual ways a split suite can pass without doing its work are the floor parser (risk 1), the floors themselves (risk 4, live at HEAD), and test-core's lack of a floor (risk 2). The awk reads Apple XCTest's `Test Suite '<name>' passed at ...` line followed by `Executed N tests, with M tests skipped and 0 failures`, which is the shape `scripts/run-slow-suite.sh:24-27` matches; the skip subtraction has no test (gap 1).

## Correctness risks

1. **The floor parser fails open if XCTest's skip wording changes.** `scripts/run-slow-suite.sh:26-27` parses the `Executed N tests` line and subtracts the `with M tests skipped` clause. If that clause changes shape (for example to `with M skipped tests`), the subtraction silently stops, `ran` keeps XCTest's executed count including skips, and a suite whose tests mostly XCTSkip can meet its floor with fewer tests run. At this commit `MaskDifferentialTests` has 3 of 7 tests skip (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:506, 693, 757`) against a floor of 4 (`.github/workflows/ci.yml:105`), so the subtraction is load bearing: without it, 7 is counted where 4 ran.

2. **test-core has no floor (pre-existing).** `.github/workflows/ci.yml:58` runs `swift test --skip ...` with no count assertion, as the old `test` job's plain `swift test` did. The only floors in this job are the redact suites (`.github/workflows/ci.yml:61-62`). If test discovery regresses, test-core can be green with none of the non-slow suites running, and `test` goes green as long as the two slow jobs pass. The skip-list equality check (`scripts/check-workflows.sh:129`) catches an over-broad skip regex at PR time, but not a runtime discovery failure.

3. **The gate trusts that a skip came from the docs-only gate (low).** `scripts/ci-test-gate.sh:14` accepts any `skipped` result when `changes` succeeded with `code=false`, without checking why the job skipped. Today that is sound because all three macOS jobs carry the same `if:` (`.github/workflows/ci.yml:45, 85, 97`) and check-workflows enforces the exact string for the slow jobs (`scripts/check-workflows.sh:110`) and for test-core (`scripts/check-workflows.sh:77-80`). If a future edit changed one job's `if:` and check-workflows together, a non-docs skip would pass.

4. **The mask floor is stale at HEAD.** The floor is still 4 (`.github/workflows/ci.yml:105` at HEAD), but `MaskDifferentialTests` now has 22 tests, 3 of which still skip without `CHEAPSHOT_LARGE_FUZZ=1` (HEAD `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:527, 1173, 1458`), so 19 run in CI. A change that drops or compiles out 15 of those 19 still passes `test-slow-mask`. The workflow comment says "Raise a floor with its suite" (`.github/workflows/ci.yml:82`), and #121 and #122 did not. The banding floor of 8 still matches its 8 tests (HEAD `Tests/CheapshotCoreTests/OCRBandingTests.swift:99-102, 267-270`).

5. **The gate needs jq (informational).** `scripts/ci-test-gate.sh:8` pipes `NEEDS` through jq. A missing jq makes the command substitution fail, and the script exits 1 (`scripts/ci-test-gate.sh:17`), so it fails closed, not open.

## Test gaps

1. **No test covers `scripts/run-slow-suite.sh`.** The commit adds `scripts/test-ci-test-gate.sh:1-41` for the gate, but nothing exercises the floor parser (`scripts/run-slow-suite.sh:23-29`). The suite-line match (`:24`), the executed-count parse (`:26`) and the skip subtraction (`:27`) are untested. Feeding fixture logs to the same awk (a passing suite, a suite carrying `with 3 tests skipped`, a filter that matched nothing) and asserting `ran` and the exit status would close it. This is the highest-value gap, because the parser is the only guard against a renamed or compiled-out suite.

2. **The gate tests omit a `changes` result of `skipped`.** `scripts/test-ci-test-gate.sh:17-38` has no such case. The gate would treat it as not docs-only (`scripts/ci-test-gate.sh:10`) and reject a skip. `changes` has no `if:` today, so this is unlikely, but it is the one result value the tests do not cover.

3. **No test for an extra job key in `needs`.** `scripts/ci-test-gate.sh:11` counts every key except `changes`, so a job added to `test`'s needs is required to succeed or to skip under the docs gate. `scripts/check-workflows.sh:144-146` pins `needs` exactly, so the wiring is covered statically, but the gate's behaviour on an unknown key is not tested.

4. **Nothing ties the floors to the suites' real test counts.** The floors are literals (`.github/workflows/ci.yml:93, 105`), and check-workflows only requires a floor of at least 1 (`scripts/check-workflows.sh:117`). At this commit both floors were exact (8 banding tests; 7 mask tests less 3 skips). Risk 4 shows the drift this gap allows: at HEAD the mask suite runs 19 tests against a floor of 4.

5. **The skip regex is only compared as text.** `scripts/check-workflows.sh:129` proves the skip alternation equals the slow job list, but nothing runs `swift test --skip` to prove the regex matches the suites. A class rename would make test-core run the renamed suite and the slow job fail its floor with 0 tests, so the failure mode is a red check, not a silent skip.

## Follow-ups

1. Raise the `test-slow-mask` floor to 19 at `.github/workflows/ci.yml:105` (risk 4), and update the comment's "three of its seven tests" (`.github/workflows/ci.yml:81-82`).
2. Add a test for `scripts/run-slow-suite.sh` with fixture logs, run from `scripts/check-workflows.sh` beside `scripts/test-ci-test-gate.sh` (`scripts/check-workflows.sh:182`), covering the skip subtraction and the zero-test case (gap 1).
3. Add a count assertion or a floor for test-core's non-slow suites (risk 2), for example a small script that reuses the floor parser with a total floor.
4. Confirm in branch protection that `test` and `checks` are both required. The gate's own tests and the wiring assertions run in the `checks` job's workflow-check step (HEAD `.github/workflows/ci.yml:213-220`); if `checks` is not required, a broken gate could merge.
5. HEAD, introduced after this commit by CHE-251: the test-slow regex at `scripts/check-workflows.sh:117` accepts only `run-slow-suite.sh <Suite> <floor>`, while `scripts/run-slow-suite.sh:7` now also takes `[Module]`. A future test-slow job that names a module would fail the static check. Widen the regex or state that test-slow jobs use the default module.
6. If the large mask fuzz is ever enabled in CI (`CHEAPSHOT_LARGE_FUZZ=1`), revisit the mask job's 45-minute timeout (`.github/workflows/ci.yml:99`) along with the floor.

## Verdict

sound with follow-ups.

The aggregate `test` check holds: a split suite that fails, times out or is cancelled fails `test`, and a skip passes only on a docs-only pull request. The floors were exact at merge. The follow-ups are the stale mask floor at HEAD (4 against 19 tests that run), an untested skip parser, and test-core's pre-existing lack of a floor; none of them lets a failing suite pass today.
