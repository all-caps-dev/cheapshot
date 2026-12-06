# Advisory review: PR #218 (squash commit 0d710505)

Scope: the workflow and script change that makes the macOS `test-core` job run the redact engine's
portable suites once instead of twice. Reviewed commit 0d710505 and current tree origin/main 6f0ac742;
the cited files are unchanged between the two, so every file:line below holds in both. Read only: no
source or test file was changed for this review.

## Summary

The commit moves the portable-suite floors check from a second `swift test --filter` run onto the
log of the Tests step. In `.github/workflows/ci.yml:61-63` the Tests step now runs under
`shell: bash` (GitHub's bash shell adds `-eo pipefail`) and pipes through
`tee "$RUNNER_TEMP/swift-test.log"`. The floors step at `.github/workflows/ci.yml:67-68` runs
`scripts/check-redact-portable-tests.sh --log "$RUNNER_TEMP/swift-test.log"` after it. In
`scripts/check-redact-portable-tests.sh:41-57` the new `--log` branch skips `swift test`, reads the
saved log, and sets a failing status on XCTest failure lines. The floor counting in
`scripts/lib-test-floors.sh:49-77` is unchanged. `scripts/check-workflows.sh` grows new asserts that
the Tests step gates, uses `shell: bash`, ends with the tee, comes before the floors step, and that no
other test target declares a class whose name matches a floor file
(`scripts/check-workflows.sh:95-113`). `scripts/test-check-test-floors.sh:83-124` adds `--log` cases
against a stub swift, and `scripts/check-workflows.sh:336-345` proves the `--log` run starts no
swift test.

The gate chain still holds today. A nonzero `swift test` fails the Tests step through pipefail, so
the job fails and the floors step is skipped (GitHub skips later steps after a failed step unless
they carry `if:`, and `scripts/check-workflows.sh:91` forbids `if:` on the floors step). When the
floors step does run, the Tests step already exited 0, and the floors step fails on a missing or
empty log (`scripts/check-redact-portable-tests.sh:26-27`), a suite under its floor
(`scripts/check-redact-portable-tests.sh:75`), a missing three-gate test
(`scripts/check-redact-portable-tests.sh:76`), and any XCTest failure line
(`scripts/check-redact-portable-tests.sh:50`). The three-gate regex was tightened at
`scripts/check-redact-portable-tests.sh:64` so a look-alike class such as `LegacyRedactOutcomeTests`
no longer stands in for the real one; that is a strict improvement over the old `.*RedactOutcomeTests`
prefix match.

## Correctness risks

1. **The `--log` failure detector only recognises XCTest lines.** `scripts/check-redact-portable-tests.sh:50`
   greps for `Test (Case|Suite) '...' failed`, `(N unexpected)`, and `Exited with ... signal code`.
   Swift Testing reports a failure as `✘ Test "..." failed ...`, which none of those patterns match.
   The tree is XCTest-only today (no `import Testing` or `@Test` under `Tests/`), and a Swift Testing
   failure would still fail the Tests step through pipefail, so this is not a live hole. It becomes a
   hole only if a future change removes the Tests step's gating while keeping `--log`. Severity: low.

2. **The duplicate-class guard covers only `Tests/**/*.swift`.** `scripts/check-workflows.sh:109-113`
   scans every Swift file under `Tests/` except `Tests/CheapshotPortableTests/`, and fails if one
   declares a class named like a redact-portable floor file. That is the right check for today's
   layout (`Tests/CheapshotCLITests`, `Tests/CheapshotCoreTests`, `Tests/CheapshotPortableTests`), but
   a test target with a custom path in `Package.swift` outside `Tests/` would be missed, and
   `--log` could then count that class's tests toward a portable floor. Severity: low.

3. **The duplicate-class regex can false-positive on a comment or string literal.**
   `scripts/check-workflows.sh:111` matches `\bclass\s+<Suite>\b` anywhere in the file, including a
   commented-out `// class BlankCheckTests`. That would fail the `checks` job for a reason that is not
   a real collision. It fails closed (the check job goes red rather than green), so the risk is noise,
   not a missed gate. Severity: nit.

4. **`--log` trusts that the Tests step gated.** The comment at
   `scripts/check-redact-portable-tests.sh:42-48` says a Tests step that stopped gating "cannot pass
   this one". That holds for XCTest failures and for a build failure (a log with no `Executed` lines
   fails "no tests ran" at `scripts/check-redact-portable-tests.sh:74`, and every floor reads 0 for
   `scripts/check-redact-portable-tests.sh:75`), but not for
   a Swift Testing failure as in risk 1. The `check-workflows.sh` asserts at
   `scripts/check-workflows.sh:101-105` are what actually keep the step gating, so the claim is true
   only while those asserts hold. Severity: low.

5. **The ordering check picks the first step containing `swift test`.**
   `scripts/check-workflows.sh:96` uses `tcs.index { |s| s["run"].to_s.include?("swift test") }`. Today
   the Tests step is the only such step, so it is correct. A second step that mentions `swift test`
   (for example a `--list-tests` probe) is already refused today: the CHE-226 block requires exactly
   one `swift test` step in test-core (`scripts/check-workflows.sh:177-180`) while any test-slow job
   exists, and `scripts/test-floors/slow/` holds three. The first-match pick could only point at the
   wrong step if the test-slow jobs were removed, which skips that block. Severity: nit.

6. **The `--log` comment cites an `XCTExpectFailure` that no longer exists.** The rationale at
   `scripts/check-redact-portable-tests.sh:47-48` says the plain failure count is not used because
   `RedactionGapTests` has an `XCTExpectFailure` that adds to the count. Today `XCTExpectFailure`
   appears only in comments at `Tests/CheapshotPortableTests/RedactionGapTests.swift:1` and
   `Tests/CheapshotPortableTests/RedactionGapTests.swift:10`; there is no active wrapper in the tree.
   The defensive choice is still reasonable for a future expected failure, but the stated reason is
   now hypothetical and would mislead a reader who checks. Severity: nit.

7. **The `--log` line reports the whole-run total as `executed`.**
   `scripts/check-redact-portable-tests.sh:71-72` labels the count "executed in the whole run" and
   fills it from the largest `Executed N tests` line across all suites
   (`scripts/check-redact-portable-tests.sh:61`). The `> 0` check at
   `scripts/check-redact-portable-tests.sh:74` is therefore satisfied by any suite in the run; the
   real guard is the per-suite floor check at `scripts/check-redact-portable-tests.sh:75`. The label
   at `scripts/check-redact-portable-tests.sh:71` already says "whole run", so the printed number is
   not easily mistaken for the portable total; the only residue is the weaker `> 0` check under
   `--log`, which the floors cover. Severity: nit.

## Test gaps

1. **No self-test for the new `check-workflows.sh` YAML asserts.** The ordering, `shell: bash`, tee
   suffix, and duplicate-class checks at `scripts/check-workflows.sh:95-113` are static asserts over
   `.github/workflows/ci.yml`. The stub section at `scripts/check-workflows.sh:328-349` tests the
   `--log` behaviour of `scripts/check-redact-portable-tests.sh`, not these asserts. Nothing mutates a
   temp copy of `ci.yml` to prove the new asserts fail when violated, unlike
   `scripts/test-check-windows-pins.sh:11-15`, which feeds YAML fixtures to its checker. The block
   reads the real file only (`scripts/check-workflows.sh:115`), so a fixture test would first need a
   path argument. A regression in the tee regex at
   `scripts/check-workflows.sh:105` or `scripts/check-workflows.sh:178` would go unnoticed.

2. **No `--log` case for a failed test case in a non-portable suite (minor).**
   `scripts/test-check-test-floors.sh:96-99` appends a failed case line for `BlankCheckTests`, a
   portable suite. A non-portable failure is partly pinned already:
   `scripts/test-check-test-floors.sh:100-102` appends a failed-suite line for the
   `CheapshotCoreTests.xctest` bundle and expects `--log` to fail. Only a failed case line from
   `CheapshotCoreTests` or `CheapshotCLITests` is missing, and the pattern at
   `scripts/check-redact-portable-tests.sh:50` is class-agnostic, so this is a small gap.

3. **No `--log` case for a Swift Testing failure line.** Every `--log` case at
   `scripts/test-check-test-floors.sh:83-124` builds XCTest-shaped lines. If the status pattern at
   `scripts/check-redact-portable-tests.sh:50` is widened for Swift Testing later, nothing pins the
   new pattern.

4. **No test for the duplicate-class guard.** `scripts/check-workflows.sh:109-113` is new logic with
   no case in `scripts/test-check-test-floors.sh` and no separate `test-check-workflows.sh`. A bug in
   the `Regexp.escape` path or the `start_with?` filter would not be caught.

5. **No test for the Windows-drive `--log` path arm.**
   `scripts/check-redact-portable-tests.sh:21` special-cases `--log:[A-Za-z]:*` so a Windows drive
   path is not prefixed with `$PWD/`. `--log` is used only on macOS today, so the arm is dead code,
   and `scripts/test-check-test-floors.sh:118-120` tests only a POSIX relative path. Minor.

## Follow-ups

- Add a self-test that copies `.github/workflows/ci.yml` to a temp file, breaks one of the new
  asserts (drop `shell: bash`, drop the tee, move the floors step before the Tests step, add a
  duplicate class), and proves `scripts/check-workflows.sh` fails.
- Decide whether `--log` should recognise Swift Testing failure lines
  (`scripts/check-redact-portable-tests.sh:50`), or add a comment stating it is XCTest-only and
  relies on the Tests step's pipefail.
- Update the `XCTExpectFailure` rationale at `scripts/check-redact-portable-tests.sh:47-48`, or add
  a real expected-failure test so the rationale is exercised.
- Extend the duplicate-class guard at `scripts/check-workflows.sh:109` to read the test target paths
  from `Package.swift`, or document the `Tests/` assumption in the comment.
- Optional: in `--log` mode, print the portable-suite total next to the whole-run total already
  labelled at `scripts/check-redact-portable-tests.sh:71-72`.

## Verdict

sound with follow-ups

No gate is skipped and no failing job can pass today. The Tests step still gates through
`shell: bash` and pipefail (`.github/workflows/ci.yml:61-63`, enforced by
`scripts/check-workflows.sh:101-105`), the floors step runs only after a green Tests step
(`scripts/check-workflows.sh:91`, `scripts/check-workflows.sh:95-98`), and it still enforces every per-suite floor, the three-gate
test, and a non-empty log (`scripts/check-redact-portable-tests.sh:26-27`,
`scripts/check-redact-portable-tests.sh:64`, `scripts/check-redact-portable-tests.sh:75-76`). The
tightened three-gate regex at `scripts/check-redact-portable-tests.sh:64` and the new duplicate-class
guard at `scripts/check-workflows.sh:109-113` widen the checks rather than narrow them. The remaining
items are about future-proofing and test coverage, not about the merged behaviour.
