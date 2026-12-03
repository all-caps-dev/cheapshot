# Advisory review: PR #133, Layout pitch pins (CHE-157)

Reviewed commit: `aad380e31b861e974c27124484e62ec5edc5f103`, "tests: pin Layout.rowPitch, isTight and median on finite inputs (CHE-157) (#133)", 2026-12-03.

Scope: advisory only. This ships nothing and changes no source or test file. It reads the commit and the current tree at `bfe564e` (origin/main, the base of this review's branch). `git diff aad380e HEAD -- Sources/CheapshotPortable/OCR/Layout.swift Tests/CheapshotPortableTests/LayoutPitchTests.swift` is empty, so the line numbers below hold at both commits. One filtered run was made for evidence: `swift test --filter LayoutPitchTests` executed 8 tests with 0 failures on this Mac.

## Summary

PR #133 adds one file and changes nothing else: `Tests/CheapshotPortableTests/LayoutPitchTests.swift` (82 lines, 8 test methods). It gives `Layout.rowPitch`, `Layout.isTight` and `Layout.median` direct tests, which they did not have. `rowPitch` and `isTight` were previously reached only through `columns` (`Layout.swift:166`), `sorted` (`Layout.swift:222`) and `monospaceRuns` (`Layout.swift:327`), and `median` only through those and `OCR.swift:461`.

The focus of this review was whether the pins assert exact values that would fail if the behaviour changed. They do. I walked every assertion against the implementation and against plausible mutations: a mean instead of a median, a midrange, the unsorted middle element, a missing sort, a pairwise or running-median tolerance check instead of the full spread, and a removed `m > 0` guard. The fixtures are skewed and unsorted where that matters (`LayoutPitchTests.swift:39-40`, `:74-75`, `:79-80`), and the guard cases are sharp: a negative median (`:65`) and a `-0.0` median (`:68`) are the two inputs that a guardless `isTight` would wrongly accept, and the file's own comment says so (`:60-68`). Every expected value is exactly representable in binary floating point (20, 15, 12, 11, 2, 2.5), so exact `XCTAssertEqual` on `CGFloat` is not flaky here.

## Correctness risks

No source changed, so these are risks in the pins, not in shipped behaviour.

1. **The `m > 0` fallback in `rowPitch` is unreachable and unpinned.** Heights are filtered to `$0 > 0` (`Layout.swift:107`), so `median` of a non-empty list is always positive and the ternary at `Layout.swift:110` never takes its `1` arm. A mutation of that arm cannot fail any test, including `LayoutPitchTests.swift:26` and `:30`, which exercise the separate empty-after-filter guard at `Layout.swift:108`. Pre-existing dead code, reported here because the PR claims to pin `rowPitch` and cannot pin this branch.

2. **Negative heights are filtered and never pinned.** `Layout.swift:107` drops any non-positive height, so `rowPitch(lines([-5, 10]))` returns 10. No fixture has a negative height (`LayoutPitchTests.swift:29-41`), so the drop is untested; only the all-zero case at `:30` reaches the filter's empty result.

3. **The tolerance boundary is not pinned.** `Layout.swift:261` uses `<= monospaceTolerance`. No fixture sits exactly at 3 percent, so a `<` mutation would keep every assertion at `LayoutPitchTests.swift:45-57` green. The closest accepted case, 0.3 over 10.1 (`:49`), is about 2.97 percent, and the closest rejected case, 0.4 over 10.2 (`:53`), is about 3.92 percent, so both sides have slack that hides an inclusive/exclusive change.

4. **`median([])` traps and no test states the precondition.** `Layout.swift:250` indexes `s[0]` when the count is even, which is out of range on an empty array. Today it is safe because both callers guard (`Layout.swift:108`, `Layout.swift:258`), but the pin at `LayoutPitchTests.swift:73-81` never exercises the empty input, and the doc comment at `Layout.swift:248` does not state that the array must be non-empty. A future caller would trap in release, not fail closed.

5. **The pins do not reach Windows, and the per-suite floor does not name this suite.** On macOS the suite runs through the plain `swift test` job (`.github/workflows/ci.yml:58`), so a deletion or rename is caught there. On Windows it is outside the selected filter (`.github/workflows/ci.yml:172`, `CheapshotPortableTests.(LayoutTests|TokensTests|LedgerTests|LedgerMigrationTests)`) and outside the redact floor list (`scripts/check-redact-portable-tests.sh:12`, `:19-25`), so it never runs in CI there and the floor guard would not miss it if it vanished. Given the functions are portable and the file compiles from portable types, that is a coverage gap rather than a build risk.

6. **One assertion does not distinguish the check it names.** The "interior outlier" case (`LayoutPitchTests.swift:55`) has its maximum at 10.4, so an ends-only implementation would reject it too; only the drift case (`:56`, steps of 0.2 that span 0.4) separates the full spread from a pairwise or running-median check. The comment at `:54` claims more than that single line proves. Not a defect, since `:56` covers it.

## Test gaps

1. No case exactly at the tolerance, so `<=` versus `<` at `Layout.swift:261` is unpinned (`LayoutPitchTests.swift:45-57`).
2. No negative height through `rowPitch`, so the `> 0` filter at `Layout.swift:107` is only pinned by the all-zero input at `LayoutPitchTests.swift:30`.
3. No test of `rowPitch`'s `m > 0` arm (`Layout.swift:110`); it is unreachable and cannot be covered without a source change.
4. No direct test of `median` on an empty array (it traps, `Layout.swift:250`), on one element, or on negative values; the odd/even pins at `LayoutPitchTests.swift:73-81` use only positive, small values.
5. NaN ordering is out of scope by the file header (`LayoutPitchTests.swift:4-6`), deferred to CHE-140.
6. The suite is absent from the Windows portable filter (`.github/workflows/ci.yml:172`) and from the per-suite floors (`scripts/check-redact-portable-tests.sh:19-25`), so its presence is checked on macOS only (`.github/workflows/ci.yml:58`).

## Follow-ups

1. Add one `isTight` case whose spread over median is exactly `monospaceTolerance` to pin the `<=` at `Layout.swift:261`. `isTight([197, 203])` does it: the median is 200 and `(203 - 197) / 200` rounds to the same double as the literal `0.03`, so `<=` accepts and `<` rejects. A pair such as 10 and 10.3 over a median of 10.15 does not land exactly.
2. Add `rowPitch(lines([-5, 10])) == 10` to pin the non-positive filter at `Layout.swift:107`.
3. Either delete the unreachable `m > 0` arm at `Layout.swift:110` or leave it with a comment saying it cannot be tested; the PR's claim to pin `rowPitch` should not imply otherwise.
4. State `median`'s non-empty precondition at `Layout.swift:248`, or return a defined value for empty input, so a future caller does not trap.
5. Add `LayoutPitchTests` to the Windows portable filter at `.github/workflows/ci.yml:172` or to the floor list at `scripts/check-redact-portable-tests.sh:19-25`, so the suite's presence is guarded where it runs.
6. Optionally pin `median` on a single element and on negative values to close gap 4.

## Verdict

sound with follow-ups

The pins are exact and would fail under the mutations they target, including the two guard cases that no other fixture reaches. No finding here needs a source fix; the follow-ups are extra cases and one dead branch to note or remove.
