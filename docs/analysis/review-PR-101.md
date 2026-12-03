# Advisory review: PR #101, the Windows redact floors gate (CHE-136)

Reviewed commit: `1a22de7830d997be16d21d348e3d8ca855c226a9`, "ci: gate the Windows job on the redact engine's per-suite floors (CHE-136) (#101)", 2026-12-01.
Scope: advisory only. It ships nothing and does not stand in for pre-push-review. It reads the commit and the tree at origin/main `2f0e9d3` (the base of this review's branch). Citations of `.github/workflows/ci.yml`, `scripts/check-workflows.sh` and `scripts/check-redact-portable-tests.sh` are at `1a22de7`; test files and `CHANGELOG.md` are cited at HEAD (`2f0e9d3`). Since `1a22de7`, #120 (`bfe564e`) moved the Windows Cookie differential fuzz out of `windows-core` into its own `windows-cookie-fuzz` job and made the floors script drop that suite on Windows, and #136 (`0072ec9`) added three tests to `OutputNamingTests`; where that changes a finding, the finding says so. Evidence is a static read plus two filtered macOS `swift test` runs made by the builder, `BlankCheckTests` and `TokenRuleScalingMeasurementTests`, to read the XCTest summary format; the full suite was not run.

## Summary

The commit takes the redact floors step in `windows-core` from advisory to gating. It removes `continue-on-error: true` and the step's own `timeout-minutes: 20` (`ci.yml:160-166`), lowers the job limit from 45 to 30 minutes (`ci.yml:134`), and adds `windows-core` to the `gating` list that `scripts/check-workflows.sh` enforces (`check-workflows.sh:56, 72-89`). The comments, the CHANGELOG entry (`CHANGELOG.md:40`) and the Cookie differential test's header follow.

Can the Windows gate pass while a redact suite ran fewer tests than its floor? By the comparison itself, no: `scripts/check-redact-portable-tests.sh:54` fails unless the parsed count is at least the floor. Two things decide whether the parsed count is real. First, the per-suite parse (`check-redact-portable-tests.sh:33-40`) matches the bare class name, which is what macOS XCTest prints (`Test Suite 'BlankCheckTests' passed`, then `Executed 5 tests`), and the skip subtraction works there (`Executed 1 test, with 1 test skipped` counts 0). A format change that drops the suite line fails closed: the count is 0, under the floor. Second, the skip subtraction is the one fail-open path: if Windows XCTest counts a skipped test as executed but does not print "with N tests skipped", a suite can meet its floor with fewer real tests. No floored suite skips on CI: the only XCTSkip in them is the Cookie repo sweep (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:273`), which does not fire in a checkout, and since #120 that suite is not in the Windows floors run at all. So that path is latent, not active.

At merge the floors matched the portable counts: RedactOutcomeTests 9, BlankCheckTests 5, ImageFormatTests 1, RedactDefaultsTests 1, MetadataScrubJPEGTests 25 (26 less the one behind `#if canImport(ImageIO)` at `MetadataScrubJPEGTests.swift:786`), MetadataScrubPNGTests 19, OutputNamingTests 15, JPEGScanVerifierTests 22 (31 less the 9 behind `JPEGScanVerifierTests.swift:353-605`), CookieChainDifferentialTests 3. The one `#if !os(Windows)` inside a floored suite (`OutputNamingTests.swift:339-342`) trims two bad paths inside a test, not a test, so it does not change the count. At HEAD two counts have moved: RedactOutcomeTests is 10 and its floor was raised to match, but OutputNamingTests is 18 while its floor is still 15 (HEAD `scripts/check-redact-portable-tests.sh:20`), so that suite can lose three tests and still pass (risk 6).

At the job level, one thing the commit does not change: `windows-core` is not part of the aggregate `test` check (`ci.yml:113`, enforced at `check-workflows.sh:144-146`), which by design covers only the macOS test jobs (`ci.yml:107-111`). A green `test` therefore does not mean the Windows floor step passed; that depends on branch protection naming `windows-core`, which the tree does not record.

## Correctness risks

1. **The merge gate may not include the Windows job.** The aggregate `test` job needs only `changes`, `test-core` and the two `test-slow` jobs (`ci.yml:113`), and `check-workflows.sh:144-146` enforces exactly that list, so `windows-core` is deliberately outside it. A failing `windows-core` run reports as its own red check; if branch protection requires only `test`, or a list that omits `windows-core`, a PR can merge with the floor step red. The commit makes the step gate, not the merge. Still true at HEAD, and the same holds for `windows-cookie-fuzz`.

2. **The skip subtraction is proven only on macOS.** `check-redact-portable-tests.sh:37` subtracts "with N tests skipped", and the comment at `check-redact-portable-tests.sh:32` asserts "XCTest prints the same lines on macOS and Windows". If swift-corelibs-xctest on Windows counts a skipped test as executed but words the summary without that clause, `suite_count` returns the full executed count, so a suite with skipped tests meets its floor with fewer real tests. No floored suite skips on CI today (see the Summary). At HEAD the same awk also guards the Windows Cookie fuzz in `scripts/run-slow-suite.sh:30`, where the repo sweep is the one test that can skip.

3. **`suite_count` reads the first Executed line after the suite line, whichever suite it belongs to.** The awk sets `want` on the suite line and takes the next "Executed N tests" line it sees (`check-redact-portable-tests.sh:35-38`), so if a suite's passed line is not followed by its own summary, the next suite's count is attributed to it. On macOS every suite line carries its own summary, so this is reachable only when a summary is missing, for instance a crashed process, which also fails the run on its exit status (`check-redact-portable-tests.sh:59`). Minor.

4. **At merge, the job limit was the only bound on the floors step.** The step's `timeout-minutes: 20` is gone (`ci.yml:160-166`), so the whole-job limit of 30 (`ci.yml:134`) covered the Cookie fuzz as well, justified by one measured Windows run (about 15 minutes for the job, `ci.yml:131-133`; about 11 for the fuzz, `CHANGELOG.md:55`). A hang still failed the job, so gating held, but a slower runner could turn a healthy step red. That is what happened: #120 records the fuzz growing to about 21 minutes on Windows after CHE-180 and pushing `windows-core` past 30 (HEAD `.github/workflows/ci.yml:131-133`), and moved it to `windows-cookie-fuzz` with a 45-minute limit. Superseded at HEAD.

5. **`check-workflows.sh` does not assert what makes the job Windows.** The `windows-core` branch (`check-workflows.sh:72-89`) checks gating, the exact `run` line and `shell: bash`, but not `runs-on: windows-latest` (`ci.yml:130`) or the portable build step (`ci.yml:152-153`). If a later edit moved the job to another runner, the floors step would still run and pass, and the "Windows" gate would silently stop testing Windows ICU. At HEAD the check asserts `runs-on: windows-latest` for `windows-cookie-fuzz` (HEAD `scripts/check-workflows.sh:176`) but still not for `windows-core`.

6. **The OutputNamingTests floor is stale at HEAD.** #136 added three portable tests (18 at HEAD, none behind a platform guard) without raising the floor from 15 (HEAD `scripts/check-redact-portable-tests.sh:20`). On both platforms the suite can lose three tests and the floors step stays green. Not a defect in #101, which was exact at merge; it is gap 4 happening.

7. **The old CHANGELOG line still says "without gating".** `CHANGELOG.md:166` says `windows-core` runs the same script "without gating". It is a historical entry under an older release and the new entry at `CHANGELOG.md:40` supersedes it. Docs only.

## Test gaps

1. **The skip subtraction has no Windows fixture.** `check-redact-portable-tests.sh:37` is proven against live macOS output only, and the comment at `check-redact-portable-tests.sh:32` is an assertion, not a test. The only skip in a floored suite (`CookieChainDifferentialTests.swift:273`) does not fire in a checkout, so no CI run exercises the subtraction on Windows.

2. **The `windows-core` branch of `check-workflows.sh` has no self-test.** The only exercise is against the real `ci.yml`, which passes. `check-workflows.sh:181-182` runs `test-ci-changes.sh` and `test-ci-test-gate.sh`, and there is no self-test of `check-workflows.sh` itself. A change that re-adds `continue-on-error` to the step would be caught by the check, but nothing proves the check still rejects it after an edit to the check.

3. **The floors script's own guard is never run in CI.** `check-redact-portable-tests.sh:9-10` documents a `[filter]` argument whose only purpose is to prove that a filter matching nothing fails; both CI call sites pass no argument (`ci.yml:62`, `ci.yml:166`). The "no tests ran" path (`check-redact-portable-tests.sh:60`) is therefore untested in CI.

4. **Nothing keeps a floor equal to its suite's portable count.** The pairs at `check-redact-portable-tests.sh:19-21` are maintained by hand, so a test added without raising its floor lets that suite later lose a test and still pass. Risk 6 is this gap at HEAD: OutputNamingTests runs 18 against a floor of 15.

5. **No Windows summary fixture exists.** `scripts/check-ios-core.sh:76-82` and its self-test (`scripts/test-check-ios-core.sh:62-72`) pin the XCTest summary shapes for the iOS job with synthetic logs; the redact floors script has no equivalent, so its awk (`check-redact-portable-tests.sh:33-40`) is only proven against live macOS output.

6. **`check-workflows.sh` does not assert `windows-core`'s time limit.** It asserts `timeout-minutes` for `test-core` (`check-workflows.sh:91-92`) and each `test-slow` job (`check-workflows.sh:112-113`), not for `windows-core` (`ci.yml:134`). A later edit could drop it and no check would notice; the job would fall back to the 6-hour default, which still fails a hang, but slowly.

## Follow-ups

1. Decide the merge gate: confirm branch protection requires `windows-core` (and `windows-cookie-fuzz`), or add them to `test`'s `needs` (`ci.yml:113`) and to the exact list at `check-workflows.sh:144`.
2. Raise the OutputNamingTests floor to 18 (HEAD `scripts/check-redact-portable-tests.sh:20`).
3. Pin the Windows summary format: add a fixture or a self-test that feeds `suite_count` a Windows-shaped log, including a skip line, and asserts the subtraction. If swift-corelibs-xctest does not print the skipped clause, count skips another way (the `Test Case '...' skipped` lines) so the floor stays real on Windows.
4. Add a self-test that mutates a copy of `ci.yml` and asserts the `windows-core` branch rejects a `continue-on-error` step, a job-level `if:`, a wrong shell and a wrong `runs-on`.
5. Assert `windows-core`'s `runs-on: windows-latest`, its `swift build --target CheapshotPortable` step and its `timeout-minutes` in `check-workflows.sh`, as HEAD already does for `windows-cookie-fuzz`.
6. Run the floors script once with a filter that matches nothing, or add it to a self-test, to exercise the fail-closed path at `check-redact-portable-tests.sh:60`.

## Verdict

sound with follow-ups.

The step gates, the static check enforces it, and at merge the floors equalled the portable test counts, so a suite that disappears or is renamed fails the Windows job. The things to close are the unproven skip subtraction on Windows (the one fail-open path, latent today), the aggregate `test` check not including `windows-core`, and the OutputNamingTests floor that has drifted three below its count since #136. None of them lets a suite pass below its floor today.
