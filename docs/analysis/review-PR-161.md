# Review of PR #161: per-suite test floor files (advisory)

Advisory review of squash commit `a85213db`, merged. Nothing here ships code; no source or test
file was changed. Read the commit with `git log -p -1 a85213db`, the current tree at `566127e3`,
the two gate scripts, the floor files, the self-test, and the CI jobs that run them. Script and
test citations are at `a85213db`. Those files are unchanged at `566127e3` except
`scripts/test-check-test-floors.sh` (`:59` became two lines, so the lines after it move down one),
`scripts/check-workflows.sh` (from `:211`; the self-test call at `:230` is at `:268` now),
`Tests/CheapshotPortableTests/GoldenTests.swift:26` and the `RedactorTests` floor file, all
changed by `2f201d00` (CHE-250) and `566127e3` (CHE-182). `.github/workflows/ci.yml`
citations are at `566127e3`, since later PRs moved its lines.

**Scope.** Whether the per-suite floor files let a suite lose tests or go ungated on macOS or
Windows.

**Evidence.** The builder (DeepSeek) read the code. The morning review (Claude) checked every
citation, counted test methods per suite at both commits, and ran both gate scripts from
`e6b98f94` against a stub `swift` and a stub `uname` (cases A to F below are those runs); it also
ran git's union driver in a scratch repo.

**TLDR:** The floor files do what the commit says for the suites they list: a listed suite under
its floor, a missing suite, a bad floor file, or a skipped test fails, and the self-test proves
those cases. Two things changed for the worse. The redaction gate lost its exact total, so a test
added without raising its suite's floor is unguarded: `CookieChainTests` already runs 48 against a
floor of 47 at `566127e3`. And a suite with no floor file stays outside the gate, as it did before
the PR. Verdict: sound with follow-ups.

## Summary

PR #161 removes the exact-total redaction check and the inline floors block, and replaces them
with one floor file per suite under `scripts/test-floors/redaction/` and
`scripts/test-floors/redact-portable/`. Both gate scripts source `scripts/lib-test-floors.sh`,
which lists the floor files, validates each name and number, builds the `swift test --filter`
from the suite names, and compares each suite's executed count to its floor
(scripts/lib-test-floors.sh:10-33, 39-67; scripts/check-redaction-tests.sh:14-16;
scripts/check-redact-portable-tests.sh:16-28). The redaction script's exact total
(`expected=204`, checked with `-eq` before the PR) is replaced by `executed > 0` plus a per-suite
floor check (scripts/check-redaction-tests.sh:36-37), and the portable script keeps its three-gate
test name check and its Windows exclusion of `CookieChainDifferentialTests`
(scripts/check-redact-portable-tests.sh:25, 40, 51).

The commit also adds `scripts/test-check-test-floors.sh`, which runs both scripts against a stub
`swift` and a synthetic XCTest log built from the real floor files (scripts/test-check-test-floors.sh:28-46),
and runs it from `scripts/check-workflows.sh:230`. A new `testGoldenCaseNumbersAreUnique` catches
two golden cases sharing an `NN` number (Tests/CheapshotPortableTests/GoldenTests.swift:39-54), and
`testGoldenCases` becomes a minimum count of 68 (GoldenTests.swift:26). `.gitattributes:8` sets
`CHANGELOG.md merge=union` so parallel PRs adding lines to the same section keep both.

At the commit every redaction floor equals its suite's test-method count, and so do the portable
floors except the documented Apple-only gaps (FlatPDFCheck, FlatPDFWriter, JPEGScanVerifier,
MetadataScrubJPEG) and `OutputNamingTests` (Correctness risk 2).

The conflict goal is met: each suite's floor is its own file, so two PRs that raise different
suites, or add new ones, do not edit the same line. The gaps are coverage and staleness, not a
broken gate. The gate's suite set is only the files present (Correctness risk 1, not new), a floor
is a minimum so tests above it can be deleted (Correctness risk 2, new for the redaction group),
the golden count is a minimum too (Correctness risk 3), and the CHANGELOG union driver can bring
back a deleted line (Correctness risk 4). Nothing here redacts or paints less than main: the commit
changes tests and CI only.

## Correctness risks

1. **The gate's suite set is only the floor files present, so a suite can leave the gate
   (medium; not new in #161).** `floors_list` enumerates `"$1"/*` (scripts/lib-test-floors.sh:11)
   and `floors_filter` builds the filter from that list (scripts/lib-test-floors.sh:32;
   scripts/check-redaction-tests.sh:15-16; scripts/check-redact-portable-tests.sh:17, 28). Nothing
   compares that list to the test target. A new `*Tests` class with no floor file, or a deleted
   floor file, is simply absent from the filter and from `floors_short`: with the `IPAddressTests`
   floor file removed and the suite absent from the log, the redaction gate passes and the built
   filter no longer names it (case F, measured). On macOS, test-core's plain `swift test` still
   runs every class (.github/workflows/ci.yml:57-58), so the class stays exit-status gated. On
   Windows, windows-core runs only the two floor scripts (.github/workflows/ci.yml:172-174,
   180-182) plus a fixed, `continue-on-error` "other portable tests" filter
   (.github/workflows/ci.yml:185-187), so a portable class outside the floor files and outside that
   filter is not run there at all. Failure scenario: a PR adds a portable class and forgets its
   floor file; Windows CI is green with the class never run. At the commit, `OutputNameCounterTests`
   (6 test methods, pure text, no platform guard; added by #137, CHE-161) is a redact output-naming
   suite in neither floor group and not in the windows-core filter, so it never runs on Windows; so
   are `BandsTests` (15) and `ReadCoverageTests` (14), whose only `#if` guards an import
   (Tests/CheapshotPortableTests/BandsTests.swift:5-7). The old inline filter and floors block had
   the same property: a class not listed there was not run either, so #161 neither causes nor fixes
   this. Note also that windows-core is not in the aggregate `test` job's needs
   (.github/workflows/ci.yml:128), and the workflow says it is not part of the required test check
   (.github/workflows/ci.yml:202-203), so the redaction gate, which runs only there, does not block
   a merge on its own.

2. **A floor is a minimum, and an over-floor suite only warns (medium; new for the redaction
   group).** scripts/lib-test-floors.sh:5-6 says adding tests without raising the floor passes;
   `floors_short` prints `::warning::` when `ran > floor` (scripts/lib-test-floors.sh:59-61) but
   the failure test is `ran >= floor` (scripts/lib-test-floors.sh:62). On macOS the portable gate
   passes no warning dir (`notes=` at scripts/check-redact-portable-tests.sh:26), so an over-floor
   portable suite is silent there.
   - Redaction group, new in #161: before the PR the redaction gate required exactly 204 tests
     (`expected=204` and `-eq` at `a85213db~1:scripts/check-redaction-tests.sh:10, 27`), so a PR that
     added a test had to bump the total and any deleted test failed. Now an added test is guarded
     only once someone raises its suite's floor. This already happened: #170 (`e6b98f94`) added a
     test to `CookieChainTests` (48 test methods at `e6b98f94` and at `566127e3`) without raising
     `scripts/test-floors/redaction/CookieChainTests` from 47. With 48 run the gate passes with a
     `::warning::` (case D, measured); with one of the 48 deleted it passes with no warning (case
     E, measured).
   - Portable group, carried over: `OutputNamingTests` has 20 test methods at the commit
     (Tests/CheapshotPortableTests/OutputNamingTests.swift:93-746) and its floor file is 15
     (scripts/test-floors/redact-portable/OutputNamingTests:1), a value copied from the old inline
     floors block (`a85213db~1:scripts/check-redact-portable-tests.sh:22`). None of the 5 extra is
     behind an Apple-only guard (the only `#if` is inside one test body, OutputNamingTests.swift:339).
     Delete any 5 and the gate passes on macOS with no warning (case A, measured). On Windows the
     full suite already runs 20, so every windows-core run, on any PR, prints the same
     `::warning::` telling that PR to raise the floor (case C, measured): a standing warning that
     readers learn to ignore.

3. **The golden-case count is a minimum too (low).** `testGoldenCases` now asserts
   `names.count >= 68` (Tests/CheapshotPortableTests/GoldenTests.swift:26), so deleting case 69 or
   higher passes. There were exactly 68 cases at the commit. At `566127e3` there are 69: `2f201d00`
   (CHE-250) added `69-bearer-base64.txt` and raised the minimum to 69 in the same commit
   (`566127e3:Tests/CheapshotPortableTests/GoldenTests.swift:26`), so today every case is still
   guarded; the gap opens with the first case added without raising the minimum.
   `testGoldenCaseNumbersAreUnique` (GoldenTests.swift:39-54) catches duplicate numbers but not a
   missing case above the minimum. It groups by the leading digit string (GoldenTests.swift:46-50), so
   `68-foo.txt` and `068-bar.txt` do not clash (read). Failure scenario: a PR adds case 70 without
   raising 69 and a later change deletes it; the count test still sees 69 cases and passes.

4. **The CHANGELOG union driver is unchecked (low).** `.gitattributes:8` sets
   `CHANGELOG.md merge=union`. Union merge resolves a conflicting hunk by keeping both sides' lines,
   with no check of order or duplicates, and no script checks the result. Measured in a scratch
   repo: when one branch deletes a stale line and the other adds a line right after it, the merge
   succeeds and the deleted line comes back. Failure scenario: one PR removes a stale entry while
   another adds an entry next to it; the merged CHANGELOG carries the stale line again and CI does
   not notice.

## Test gaps

1. **No check that every test class in the target has a floor file.** The self-test builds its log
   from the floor files (scripts/test-check-test-floors.sh:31) and never enumerates the test
   target, so a missing floor file is invisible. `scripts/check-workflows.sh:203-210` checks only
   that `CookieChainDifferentialTests` keeps its filter and floor on macOS and leaves both on
   Windows, not that the floor set matches the classes. See scripts/test-check-test-floors.sh:28-46.

2. **No check that a floor matches the real count.** `make_log` gives each suite exactly its floor
   (scripts/test-check-test-floors.sh:32, 42), so a stale floor passes. The `OutputNamingTests`
   floor (15) is 5 below the class's 20 methods
   (Tests/CheapshotPortableTests/OutputNamingTests.swift:93-746), and `CookieChainTests` is now 1
   below (48 methods, floor 47 at `566127e3`); the self-test catches neither.

3. **The portable gate's over-floor warning is untested.** The self-test's stub `uname` is Darwin
   (scripts/test-check-test-floors.sh:18), and the portable script suppresses warnings on Darwin
   (scripts/check-redact-portable-tests.sh:26), so the `::warning::` path in `floors_short`
   (scripts/lib-test-floors.sh:59-61) is only exercised for the redaction script
   (scripts/test-check-test-floors.sh:58-61); for the portable script only its absence on Darwin is
   checked (scripts/test-check-test-floors.sh:71-73), never its presence on Windows.

4. **No test deletes a floor file.** The self-test writes a typo file and a misnamed file
   (scripts/test-check-test-floors.sh:11-13, 82-98) and drops a suite from the log
   (`Suite:drop`, scripts/test-check-test-floors.sh:34, 63, 75), but never removes a real floor
   file, so the "a suite with no floor file is ungated" behavior (case F) is not pinned.

## Follow-ups

1. **Anchor the gate's suite set to the test target.** Add a check that every `*Tests` class the
   two groups are meant to cover has a floor file, and that every floor file names a real class,
   run from `scripts/check-workflows.sh:230`. The simplest is a script that lists the classes in
   `Tests/CheapshotPortableTests`, subtracts an explicit list of classes that are deliberately
   outside both gates (with a reason each), and diffs the rest against
   `scripts/test-floors/redaction/` and `scripts/test-floors/redact-portable/`. Start by deciding
   whether `OutputNameCounterTests` belongs in redact-portable. This closes Correctness risk 1.

2. **Raise the stale floors.** Set `scripts/test-floors/redact-portable/OutputNamingTests` to 20
   (this also ends the standing Windows warning) and `scripts/test-floors/redaction/CookieChainTests`
   to 48. This closes Correctness risk 2 for the present cases.

3. **Make a test added without a floor raise fail somewhere.** Either fail the redaction gate when
   a suite runs over its floor on Windows (where its floors are the real count), or keep the
   warning but add the floor-versus-method-count check from Test gap 2. On macOS, pass a warning
   dir too and accept the documented Apple-only extras, or warn only when the extra is not one of
   the documented Apple-only tests (PDFKit, ImageIO). This addresses Correctness risk 2.

4. **Close the golden-case gap.** Make `testGoldenCases` assert that the case count equals the
   highest case number (a contiguous set), or raise the minimum in the same PR as each new case, so
   a deleted case above the minimum (69 at `566127e3`) fails. Normalize the number with `Int(digits)` so `68` and `068` clash.
   This closes Correctness risk 3.

5. **Validate the CHANGELOG after a union merge, or accept it.** A cheap check in
   `scripts/check-workflows.sh` or a pre-push step for duplicate lines in the current section would
   catch duplicates; a line brought back after deletion needs a human look at the merge. This
   addresses Correctness risk 4.

6. **Move the self-test's scratch floor files out of the real tree.**
   scripts/test-check-test-floors.sh:11-13 writes `ZZTypoTests` and `ZZMisnamedTest` into
   `scripts/test-floors/redaction/`. A concurrent run of the redaction gate in the same checkout
   could see them. Use a temp copy of the floor dir. Low.

## Verdict

sound with follow-ups

The mechanism does what it claims for the suites it lists: the floor files are read per suite, the
filter is built from them, a listed suite under its floor, a missing suite, a bad floor file, and a
skipped test all fail, and the self-test proves those cases against a stub `swift`. The conflict
goal is met because each suite's floor is its own file. The cost is that the redaction group traded
an exact total for minimums, so a new test is unguarded until its floor is raised, which
`CookieChainTests` already shows at `566127e3` (Correctness risk 2). A suite with no floor file is
outside the mechanism, as before (Correctness risk 1), the golden count is a minimum (Correctness
risk 3), and the CHANGELOG union driver can bring back a deleted line (Correctness risk 4). None of
these breaks a gate today; each is closed by a small follow-up. Nothing here redacts or paints less
than main: the commit changes tests and CI only.
