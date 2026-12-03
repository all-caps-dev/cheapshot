# Advisory review: PR #101, the Windows redact floors gate (CHE-136)

Reviewed commit: `1a22de7830d997be16d21d348e3d8ca855c226a9`, "ci: gate the Windows job on the redact engine's per-suite floors (CHE-136) (#101)".
Scope: advisory only. It ships nothing and does not stand in for pre-push-review. It reads the commit and the current tree. `.github/workflows/ci.yml` and `scripts/check-workflows.sh` are unchanged since `1a22de7`, so their line numbers hold at both. `scripts/check-redact-portable-tests.sh` changed only in the RedactOutcomeTests floor since then (9 to 10), so the lines cited are the same. Evidence is a static read plus two filtered `swift test` runs made for this review, `BlankCheckTests` and `TokenRuleScalingMeasurementTests`, to read the XCTest summary format; the full suite was not run.

## Summary

The commit takes the redact floors step in `windows-core` from advisory to gating. It removes `continue-on-error: true` and the step's own `timeout-minutes: 20` (`ci.yml:160-166`), lowers the job limit from 45 to 30 minutes (`ci.yml:134`), and adds `windows-core` to the `gating` list that `scripts/check-workflows.sh` enforces (`check-workflows.sh:56, 72-89`). The comments, the CHANGELOG entry (`CHANGELOG.md:37`) and the Cookie differential test's header follow.

Can the Windows gate pass while a redact suite ran fewer tests than its floor? By the comparison itself, no: `scripts/check-redact-portable-tests.sh:54` fails unless the parsed count is at least the floor. Two things decide whether the parsed count is real. First, the per-suite parse (`check-redact-portable-tests.sh:33-40`) matches the bare class name, which is what macOS XCTest prints; I confirmed it with a filtered run (`Test Suite 'BlankCheckTests' passed`, then `Executed 5 tests`), and the skip subtraction works there (`Executed 1 test, with 1 test skipped`, so the suite counts 0). A format change that drops the suite line fails closed: the count is 0, under the floor. Second, the skip subtraction is the one fail-open path: if Windows XCTest counts a skipped test as executed but does not print "with N tests skipped", a suite can meet its floor with fewer real tests. No floored suite skips on CI today (`CookieChainDifferentialTests.swift:271` does not fire in a checkout), so that path is latent, not active.

The floors match the portable counts today: RedactOutcomeTests 10, BlankCheckTests 5, ImageFormatTests 1, RedactDefaultsTests 1, MetadataScrubJPEGTests 25 (26 less the one behind `#if canImport(ImageIO)` at `MetadataScrubJPEGTests.swift:786`), MetadataScrubPNGTests 19, OutputNamingTests 15, JPEGScanVerifierTests 22 (31 less the 9 behind `JPEGScanVerifierTests.swift:353-605`), CookieChainDifferentialTests 3. The one `#if !os(Windows)` inside a floored suite (`OutputNamingTests.swift:339`) trims two bad-path cases inside a test, not the test itself, so its count is unchanged and the floor of 15 stays exact.

At the job level, one thing the commit does not change: `windows-core` is not part of the aggregate `test` check (`ci.yml:113`, enforced at `check-workflows.sh:144`), which by design covers only the macOS test jobs (`ci.yml:107-111`). A green `test` therefore does not mean the Windows floor step passed; that depends on branch protection naming `windows-core`, which the tree does not record.

## Correctness risks

1. **The merge gate may not include the Windows job.** The aggregate `test` job needs only `changes`, `test-core` and the two `test-slow` jobs (`ci.yml:113`), and `check-workflows.sh:144` enforces exactly that list, so `windows-core` is deliberately outside it. A failing windows-core run reports as its own red check; if branch protection requires only `test`, or a list that omits windows-core, a PR can merge with the floor step red. The commit makes the step gate, not the merge.

2. **The skip subtraction is proven only on macOS.** `check-redact-portable-tests.sh:36-37` subtracts "with N tests skipped", and the comment at `check-redact-portable-tests.sh:32` asserts "XCTest prints the same lines on macOS and Windows". If swift-corelibs-xctest on Windows counts a skipped test as executed but words the summary without that clause, `suite_count` returns the full executed count, so a suite with skipped tests meets its floor with fewer real tests. Today no floored suite skips on CI: the only XCTSkip in them is the Cookie repo sweep (`CookieChainDifferentialTests.swift:271`), which needs `files.count < 10` and does not fire in a checkout. No false pass today; the risk arrives with the first skipping test in a floored suite.

3. **`suite_count` takes the largest Executed line after the suite line, not the next one.** `check-redact-portable-tests.sh:38` keeps scanning until it finds an "Executed N tests" line, so if a suite's passed line is not followed by its own summary, the next suite's count is attributed to it. On macOS every suite line carries its own summary (confirmed in both filtered runs), so this is reachable only when a summary is missing, for instance a crashed process, which also fails the run (`check-redact-portable-tests.sh:59`). Minor.

4. **The job limit is now the only bound on the floors step.** The step's `timeout-minutes: 20` is gone (`ci.yml:164-166`), so the whole-job limit of 30 (`ci.yml:134`) covers the Cookie fuzz as well. A hang still fails the job, so gating holds; but the 30 is justified by one measured Windows run (about 15 minutes for the job, `ci.yml:131-133`; about 11 for the fuzz, `CHANGELOG.md:49`), and a slower or noisy runner turns a healthy step into a red job. Fail-closed, but a false red.

5. **`check-workflows.sh` does not assert what makes the job Windows.** The new branch (`check-workflows.sh:72-89`) checks gating, the exact `run` line and `shell: bash`, but not `runs-on: windows-latest` (`ci.yml:130`) or the portable build step (`ci.yml:152-153`). If a later edit moved the job to another runner, the floors step would still run and pass, and the "Windows" gate would silently stop testing Windows ICU.

6. **The old CHANGELOG line still says "without gating".** `CHANGELOG.md:160` describes the same script as running in `windows-core` "without gating". It is a historical entry and the new entry at `CHANGELOG.md:37` supersedes it, but the two now disagree for a reader who takes line 160 as current. Docs only.

## Test gaps

1. **The skip subtraction has no Windows fixture.** `check-redact-portable-tests.sh:36-37` is proven against live macOS output only, and the comment at `check-redact-portable-tests.sh:32` is an assertion, not a test. The only skip in a floored suite (`CookieChainDifferentialTests.swift:271`) does not fire in a checkout, so no CI run exercises the subtraction on Windows.

2. **The new `windows-core` branch of `check-workflows.sh` has no self-test.** The only exercise is against the real `ci.yml`, which passes. `check-workflows.sh:181-182` runs `test-ci-changes.sh` and `test-ci-test-gate.sh`, and there is no `test-check-workflows.sh`. A mutation that re-adds `continue-on-error` to the step would be caught by the check, but nothing proves the check itself still rejects it.

3. **The floors script's own guard is never run in CI.** `check-redact-portable-tests.sh:9-10` documents a `[filter]` argument whose only purpose is to prove that a filter matching nothing fails; both CI call sites pass no argument (`ci.yml:62`, `ci.yml:166`). The "no tests ran" path (`check-redact-portable-tests.sh:60`) is therefore untested in CI.

4. **Nothing keeps a floor equal to its suite's portable count.** The pairs at `check-redact-portable-tests.sh:13-21` are maintained by hand; a test added to a suite without raising its floor lets that suite lose a test and still pass. The counts are exact today (listed in the Summary), and the RedactOutcomeTests floor was raised 9 to 10 in a later commit, so the discipline is being kept, but it is discipline, not a check.

5. **No Windows summary fixture exists.** `check-ios-core.sh:78-81` and its self-test (`scripts/test-check-ios-core.sh:64-71`) pin the XCTest summary shapes for the iOS job with synthetic logs; the redact floors script has no equivalent, so its awk (`check-redact-portable-tests.sh:33-40`) is only proven against live macOS output.

6. **`check-workflows.sh` does not assert `windows-core`'s time limit.** It asserts `timeout-minutes` for `test-core` (`check-workflows.sh:91-92`) and each `test-slow` job (`check-workflows.sh:112-113`), not for `windows-core` (`ci.yml:134`). A later edit could drop it and no check would notice; the job would fall back to the 6-hour default, which still fails a hang, but slowly.

## Follow-ups

1. Decide the merge gate: confirm branch protection requires `windows-core`, or add it to `test`'s `needs` (`ci.yml:113`) and to the exact list at `check-workflows.sh:144`.
2. Pin the Windows summary format: add a fixture or a self-test that feeds `suite_count` a Windows-shaped log, including a skip line, and asserts the subtraction. If swift-corelibs-xctest does not print the skipped clause, count skips another way (the `Test Case '...' skipped` lines) so the floor stays real on Windows.
3. Add a `test-check-workflows.sh` that mutates a copy of `ci.yml` and asserts the windows-core branch rejects a `continue-on-error` step, a job-level `if:`, a wrong shell, and a wrong `runs-on`.
4. Assert `windows-core.runs-on == windows-latest` and the `swift build --target CheapshotPortable` step in `check-workflows.sh`, so the "Windows" gate cannot silently move.
5. Run the floors script once with a filter that matches nothing, or add it to a self-test, to exercise the fail-closed path at `check-redact-portable-tests.sh:60`.
6. Keep the 30-minute job limit only with several Windows timings; until then, restore a step-level limit for the floors step so a slow fuzz fails the step, not the whole job.
7. Correct `CHANGELOG.md:160`'s "without gating" if that entry is meant to describe the current job.

## Verdict

sound with follow-ups.

The step now gates, the static check enforces it, and the floors equal the portable test counts, so a suite that disappears or is renamed fails the Windows job. The two things to close are the unproven skip subtraction on Windows, which is the one fail-open path, and the fact that the aggregate `test` check does not include `windows-core`, so the merge gate may not see a red Windows run. Neither is a defect that lets a suite pass below its floor today.
