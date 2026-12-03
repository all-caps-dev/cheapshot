# Review: PR #102, split slow macOS suites (CHE-226)

Advisory review of merged commit ddf9fc1 (`ci: run the slowest macOS suites in their own jobs (CHE-226)`, PR #102). Nothing here ships; it is a second pair of eyes for the morning review. Line numbers are from ddf9fc1 for the files the commit changed. Test-file citations are from the current tree, where those files are unchanged by the commit.

Question: can a split suite be skipped or fail without failing the required check?

## Summary

PR #102 takes the two slowest macOS XCTest suites out of the gating macOS job. `OCRBandingTests` (8 tests) and `MaskDifferentialTests` (7 tests, 3 of which XCTSkip unless `CHEAPSHOT_LARGE_FUZZ=1`) move to `test-slow-banding` and `test-slow-mask` (.github/workflows/ci.yml:83-105). The old macOS job becomes `test-core`, which skips exactly those two suites (.github/workflows/ci.yml:58). `test` becomes a small Ubuntu job that needs `changes`, `test-core` and both slow jobs, runs on `always()`, and passes only through scripts/ci-test-gate.sh (.github/workflows/ci.yml:112-122). The gate fails on any result other than `success`, and counts `skipped` as passing only when the `changes` job succeeded with `code=false` (scripts/ci-test-gate.sh:10-15). Each slow job runs through scripts/run-slow-suite.sh with a floor, because `swift test --filter` exits 0 when it matches nothing (scripts/run-slow-suite.sh:1-5, 32-35). check-workflows.sh pins the job set, the skip list, the docs-only `if:` and the aggregate `needs` (scripts/check-workflows.sh:104-129, 144-146).

Answer to the question: a split suite cannot fail without failing `test`, and it cannot be skipped without failing `test` except on a docs-only pull request. A failure, a timeout or a cancellation all produce a non-`success` result, which the gate rejects (scripts/ci-test-gate.sh:14-15). A skip is accepted only under the docs-only condition, and the slow jobs' `if:` is character-for-character the same as test-core's (.github/workflows/ci.yml:45, 85, 97), which check-workflows enforces (scripts/check-workflows.sh:109-110).

The residual ways a split suite can pass without doing its work are the floor parser (risk 1) and test-core's lack of a floor (risk 2). I checked the XCTest output format the parser reads by running `swift test --filter 'CheapshotCoreTests\.VersionTests/'` on this machine on 2026-12-03: it prints `Test Suite 'VersionTests' passed at ...` followed by `Executed 3 tests, with 0 failures (0 unexpected)`, which is the shape scripts/run-slow-suite.sh:24-27 matches. That is evidence the parser works for the no-skip case; the skip-subtraction case is untested (gap 1).

## Correctness risks

**Risk 1, medium: the floor parser fails open if XCTest's skip wording changes.** scripts/run-slow-suite.sh:26-28 parses the `Executed N tests` line and subtracts the `with M tests skipped` clause. If that clause changes shape (for example to `with M skipped tests`), the subtraction silently stops, `ran` keeps XCTest's executed count including skips, and a suite whose tests mostly XCTSkip can meet its floor with few or no tests run. Today MaskDifferentialTests has 3 of 7 tests skip (Tests/CheapshotCoreTests/MaskDifferentialTests.swift:515, 702, 766) against a floor of 4 (.github/workflows/ci.yml:105), so the subtraction is load bearing: without it, 7 is counted where 4 ran. This is the one place a split suite can go green without running its floor.

**Risk 2, medium: test-core has no floor.** .github/workflows/ci.yml:58 runs `swift test --skip ...` with no count assertion. `swift test` exits 0 when test discovery yields nothing, and the only floors in this job are the redact suites (.github/workflows/ci.yml:61-62). If discovery regresses or a future skip regex is too broad, test-core can be green with zero of the non-slow suites running, and `test` goes green as long as the two slow jobs pass. The skip-list equality check in scripts/check-workflows.sh:129 catches an over-broad regex at PR time, but it cannot catch a runtime discovery failure.

**Risk 3, low: the gate trusts the skip to come from the docs-only gate.** scripts/ci-test-gate.sh:14 accepts any `skipped` result when `changes` succeeded with `code=false`, without checking why the job skipped. Today that is sound because all three macOS jobs carry the same `if:` (.github/workflows/ci.yml:45, 85, 97) and check-workflows enforces the exact string (scripts/check-workflows.sh:109-110). If a future edit changes one job's `if:` without updating check-workflows, a non-docs skip would pass. Low, because the static check is part of the same workflow.

**Risk 4, low: whole-run cancellation is reported as cancelled, not as a failure.** .github/workflows/ci.yml:114 uses `always()` so a failed job makes `test` fail, but a cancelled workflow can leave `test` cancelled rather than failed. Branch protection treats cancelled as not-success, so merge is still blocked; the comment at .github/workflows/ci.yml:108-109 overstates the behaviour slightly.

**Risk 5, informational: the gate needs jq.** scripts/ci-test-gate.sh:7-8 pipes `NEEDS` through jq. A missing jq makes the script exit 1 (scripts/ci-test-gate.sh:17), so it fails closed, not open.

## Test gaps

**Gap 1: no test covers scripts/run-slow-suite.sh.** The commit adds scripts/test-ci-test-gate.sh:1-41 for the gate, but nothing exercises the floor parser (scripts/run-slow-suite.sh:23-29). The suite-line match (:24), the executed-count parse (:26) and the skip subtraction (:27) are untested. Suggested test: feed fixture logs to the same awk, with a passing suite, a suite carrying `with 3 tests skipped`, and a filter that matched nothing, and assert `ran` and the exit status. This is the highest-value gap because the parser is the only guard against a renamed or compiled-out suite.

**Gap 2: the gate tests omit a `changes` result of `skipped`.** scripts/test-ci-test-gate.sh:17-38 has no such case. The gate would treat it as `docs=false` (scripts/ci-test-gate.sh:10) and reject a skip. `changes` has no `if:` today, so this is unlikely, but it is the one result value the tests do not cover.

**Gap 3: no test for an extra job key in `needs`.** scripts/ci-test-gate.sh:11 counts every key except `changes`, so a future job added to `test`'s needs would be required to succeed or to skip under the docs gate. scripts/check-workflows.sh:144-146 pins `needs` exactly, so the wiring is covered statically, but the gate's runtime behaviour on an unknown key is not tested.

**Gap 4: nothing ties the floors to the suites' real test counts.** The floors are literals (.github/workflows/ci.yml:93, 105), and the counts live in Tests/CheapshotCoreTests/OCRBandingTests.swift:99-102 and 267-270 (8) and Tests/CheapshotCoreTests/MaskDifferentialTests.swift:509-766 (7, with 3 skipped at :515, :702, :766). check-workflows only requires a floor of at least 1 (scripts/check-workflows.sh:117). A floor left too low after tests are removed would pass a shrunken suite.

**Gap 5: the skip regex is only compared as text.** scripts/check-workflows.sh:129 proves the skip alternation equals the slow job list, but nothing runs `swift test --skip` to prove the regex matches the suites. A module or identifier change would make test-core run the slow suites (duplication) and the slow jobs fail on a floor of 0 (loud failure), so the failure mode is a red check, not a silent skip.

## Follow-ups

1. Add scripts/test-run-slow-suite.sh with fixture logs and wire it into scripts/check-workflows.sh:182, covering the skip subtraction and the zero-test case (gap 1).
2. Add a count assertion or a floor for test-core's non-slow suites (risk 2), for example a small script that counts discovered tests or reuses the floor parser with a high floor.
3. Confirm in branch protection that `test` and `checks` are both required. The gate's own tests and the wiring assertions run in `checks` (current tree .github/workflows/ci.yml:213, 229); if `checks` is not required, a broken gate could merge.
4. Current tree, introduced after this commit by CHE-251: scripts/check-workflows.sh:117 accepts only `run-slow-suite.sh <Suite> <floor>`, while scripts/run-slow-suite.sh:7 now also accepts `[Module]`. A future test-slow job that names a module would fail the static check. Widen the regex or state that test-slow jobs must use the default module.
5. If the large mask fuzz is ever enabled in CI (`CHEAPSHOT_LARGE_FUZZ=1`, Tests/CheapshotCoreTests/MaskDifferentialTests.swift:515), revisit the mask job's 45-minute timeout (.github/workflows/ci.yml:99) and floor 4 (.github/workflows/ci.yml:105), since 7 tests at 20,000 pages would run.
6. Note in the CHANGELOG or the workflow comment that a docs-only PR intentionally skips every macOS suite (scripts/ci-changes.sh:1-16), so a green `test` on a docs-only PR is not evidence the slow suites ran.

## Verdict

sound with follow-ups
