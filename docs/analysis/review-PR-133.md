# Advisory review: PR #133, Layout pitch pins (CHE-157)

Reviewed commit: `aad380e31b861e974c27124484e62ec5edc5f103`, "tests: pin Layout.rowPitch, isTight and median on finite inputs (CHE-157) (#133)", 2026-12-03.

Scope: advisory only. This ships nothing and changes no source or test file. It reads the commit and the tree at origin/main `2f0e9d3`, the base this review was written against. Every line number in this doc is pinned to `2f0e9d3`; the branch has since been rebased, and `Sources/CheapshotCore/OCR/OCR.swift`, `.github/workflows/ci.yml` and `scripts/check-redact-portable-tests.sh` have changed since, so read those citations with `git show 2f0e9d3:<path>`. `git diff aad380e 2f0e9d3 -- Sources/CheapshotPortable/OCR/Layout.swift Tests/CheapshotPortableTests/LayoutPitchTests.swift Sources/CheapshotCore/OCR/OCR.swift` is empty, so citations in those three files hold at both commits. `scripts/check-redact-portable-tests.sh` gained 11 lines between the two commits, all after line 21, so the lines cited from it (`:12`, `:19-21`) also hold at both. `.github/workflows/ci.yml` changed after #133: #150 (`2f0e9d3`) added `LayoutPitchTests` to the Windows filter at `.github/workflows/ci.yml:172`; risk 5 reads the file at `2f0e9d3`. Re-checked at the rebased branch HEAD `c8e74ea7` (base origin/main `81e0e645`), where `Layout.swift` and `LayoutPitchTests.swift` are unchanged from `2f0e9d3`: the only `median` caller outside `Layout.swift` is still guarded by `cells.count >= 3` (`OCR.swift:558`), the suite still runs in the plain macOS `swift test` step (`ci.yml:63`) and in the Windows step that is `continue-on-error: true` (`ci.yml:229-230`), and no file under `scripts/test-floors/` names it, so risks 4 and 5, gap 6 and follow-up 5 still hold there. One filtered run was made for evidence: `swift test --filter LayoutPitchTests` at `c8e74ea7` executed 8 tests with 0 failures on this Mac.

## Summary

PR #133 adds one file and changes nothing else: `Tests/CheapshotPortableTests/LayoutPitchTests.swift` (82 lines, 8 test methods). It gives `Layout.rowPitch`, `Layout.isTight` and `Layout.median` direct tests, which they did not have. `rowPitch` and `isTight` were previously reached only through `columns` (`Layout.swift:166`), `readingOrder` (`Layout.swift:222`) and `monospaceRuns` (`Layout.swift:327`), and `median` only through those and `OCR.swift:461`.

The focus of this review was whether the pins assert exact values that would fail if the behaviour changed. They do. I walked every assertion against the implementation and against plausible mutations, by inspection rather than executed mutation runs: a mean instead of a median, a midrange, the unsorted middle element, a missing sort, a pairwise or running-median tolerance check instead of the full spread, and a removed `m > 0` guard in `isTight`. Risks 1 to 3 below name three behaviours these pins do not reach. The fixtures are skewed and unsorted where that matters (`LayoutPitchTests.swift:39-40`, `:74-75`, `:79-80`), and the guard cases are sharp: a negative median (`:65`) and a `-0.0` median with a non-zero spread (`:68`) are the two inputs that a guardless `isTight` would wrongly accept, and the file's own comment says so (`:60-68`). Every input to the `XCTAssertEqual` pins is a small integer and every expected value is exactly representable in binary floating point (1, 20, 15, 12, 11, 2, 2.5), so exact `XCTAssertEqual` on `CGFloat` is not flaky here.

## Correctness risks

No source changed, so these are risks in the pins, not in shipped behaviour.

1. **The `m > 0` fallback in `rowPitch` is unreachable and unpinned.** Heights are filtered to `$0 > 0` (`Layout.swift:107`), so `median` of a non-empty list is always positive and the ternary at `Layout.swift:110` never takes its `1` arm. A mutation of that arm cannot fail any test, including `LayoutPitchTests.swift:26` and `:30`, which exercise the separate empty-after-filter guard at `Layout.swift:108`. Pre-existing dead code, reported here because the PR claims to pin `rowPitch` and cannot pin this branch.

2. **Negative heights count at their absolute size, and nothing pins it.** `bbox` is a `CGRect` (`Layout.swift:11`), and `CGRect.height` returns the standardized height, which is never negative: a box built with height -5 reports 5. So the `$0 > 0` filter at `Layout.swift:107` drops only zero, `-0.0` and NaN heights (`NaN > 0` is false), and `rowPitch(lines([-5, 10]))` sees [5, 10] and returns 7.5, not 10. No fixture has a negative height (`LayoutPitchTests.swift:29-41`), so this is untested; only the all-zero case at `:30` reaches the filter's empty result.

3. **The tolerance boundary is not pinned.** `Layout.swift:261` uses `<= monospaceTolerance`. No fixture sits exactly at 3 percent, so a `<` mutation would keep every assertion at `LayoutPitchTests.swift:45-57` green. The closest accepted case, 0.3 over 10.1 (`:49`), is about 2.97 percent, and the closest rejected case, 0.4 over 10.2 (`:53`), is about 3.92 percent, so both sides have slack that hides an inclusive/exclusive change.

4. **`median([])` traps and no test states the precondition.** An empty array has an even count, so `Layout.swift:250` takes the even arm and indexes `s[s.count / 2 - 1]`, which is `s[-1]`, out of range. Today it is safe because every caller guards: `rowPitch` (`Layout.swift:108`), `isTight` (`Layout.swift:258`), `emit` (`v.count >= minimumVotingLines`, which is 3, `Layout.swift:298`), the fence pass (`!voting.isEmpty`, `Layout.swift:359`) and `cellStatistics` (`cells.count >= 3`, `Sources/CheapshotCore/OCR/OCR.swift:457`). But the pin at `LayoutPitchTests.swift:73-81` never exercises the empty input, and `median` has no doc comment at all (`Layout.swift:248`), so nothing states that the array must be non-empty. A future caller would trap in release, not fail closed.

5. **On Windows the pins run but do not gate, and no floor names this suite.** On macOS the suite runs inside the plain `swift test` step (`.github/workflows/ci.yml:58`). On Windows #133 left it out of the portable filter; #150 has since added it to the "Other portable tests" step (`.github/workflows/ci.yml:172`), which is `continue-on-error: true` (`.github/workflows/ci.yml:171`). It is outside the redact floor list (`scripts/check-redact-portable-tests.sh:12`, `:19-21`), so on either platform a rename or deletion leaves CI green: plain `swift test` passes with the suite gone, and the Windows step does not gate. A coverage gap, not a build risk.

## Test gaps

1. No case exactly at the tolerance, so `<=` versus `<` at `Layout.swift:261` is unpinned (`LayoutPitchTests.swift:45-57`).
2. No negative height through `rowPitch`, so the fact that a negative box votes at its absolute size (`CGRect.height` is standardized; the `> 0` filter at `Layout.swift:107` never sees a negative value) is unpinned; the filter itself is pinned only by the all-zero input at `LayoutPitchTests.swift:30`.
3. No test of `rowPitch`'s `m > 0` arm (`Layout.swift:110`); it is unreachable and cannot be covered without a source change.
4. Nothing states `median`'s non-empty precondition (an empty array traps at `Layout.swift:250`, so XCTest cannot assert it until follow-up 4 makes it defined), and no test covers one element or negative values; the odd/even pins at `LayoutPitchTests.swift:73-81` use only positive, small values.
5. NaN ordering is out of scope by the file header (`LayoutPitchTests.swift:4-6`), deferred to CHE-140.
6. The suite runs on Windows only in a non-gating step (`.github/workflows/ci.yml:171-172`, since #150) and is absent from the per-suite floors (`scripts/check-redact-portable-tests.sh:19-21`), so nothing fails if it is renamed or deleted.

## Follow-ups

1. Add one `isTight` case whose spread over median is exactly `monospaceTolerance` to pin the `<=` at `Layout.swift:261`. `isTight([197, 203])` does it: the median is 200 and `(203 - 197) / 200` rounds to the same double as the literal `0.03`, so `<=` accepts and `<` rejects. By contrast, `isTight([9.85, 10.15])` is 3 percent in decimal (0.3 over 10), but in binary floating point the spread over median is 0.030000000000000072, so `<=` rejects it; a boundary pin must use a pair like 197 and 203 that rounds exactly.
2. Add `rowPitch(lines([-5, 10])) == 7.5` to pin that a negative box votes at its absolute height (`CGRect.height` is standardized before the filter at `Layout.swift:107`), or filter on the unstandardized `bbox.size.height > 0` in source if negative boxes should not vote.
3. Either delete the unreachable `m > 0` arm at `Layout.swift:110` or leave it with a comment saying it cannot be tested; the PR's claim to pin `rowPitch` should not imply otherwise.
4. State `median`'s non-empty precondition at `Layout.swift:248`, or return a defined value for empty input, so a future caller does not trap.
5. If the suite's presence should be guarded, give it a floor (8) in a floor script; `scripts/check-redact-portable-tests.sh:19-21` is scoped to the redact engine, so a layout floor may belong in its own list.
6. Optionally pin `median` on a single element and on negative values to close gap 4.

## Verdict

sound with follow-ups.

The pins are exact and would fail under the mutations they target, including the two guard cases that no other fixture reaches. No finding here needs a source fix; the follow-ups are extra cases and one dead branch to note or remove.
