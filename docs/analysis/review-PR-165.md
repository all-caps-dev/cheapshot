# Advisory review: PR #165, MaskFloorGuardPinTests (CHE-205)

Reviewed commit: `63e9acdf78a5e1a1450e1f53a696736dde789527`, "tests: pin the Masker floor guard's throw, empty-read and maxRounds paths (CHE-205) (#165)", 2026-12-04. Scope: advisory only. This is not a pre-push-review and it ships nothing. `git diff 63e9acdf HEAD -- Sources/CheapshotCore/Mask/Masker.swift Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift` is empty, so the line numbers below hold at both the reviewed commit and the current tree. `Tests/CheapshotCoreTests/MaskDifferentialTests.swift` did change after the commit (PR #164); its citations are the current tree's at origin/main `566127e3` (`:192-193` here were `:189-190` at 63e9acdf). Method: static read plus three temporary mutations of `Masker.swift`, each restored byte for byte; the final tree is unchanged. Filtered runs only: `swift build --build-tests`, `swift test --filter MaskFloorGuardPinTests`, `swift test --filter MaskRereadTests`. The mutations and runs were the builder's; the morning review rechecked every citation against `e6b98f94` and the failure counts by reading, and did not rebuild.

## Summary

PR #165 adds `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift` (179 lines, four tests) and changes nothing under `Sources/`. The four tests pin the CHE-152 floor guard in `Masker.settle` on an unbanded image: (a) a throwing floor read fails the mask with that error and runs once (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:90-100`), (b) the floor is not called when no pass holds an under-floor line (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:107-118`), (c) an empty floor read ends the round (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:125-143`), and (d) a floor read that keeps finding fresh lines reaches the `maxRounds` refusal (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:151-173`). The guard itself is at `Sources/CheapshotCore/Mask/Masker.swift:957-961`, and its refusal at `Sources/CheapshotCore/Mask/Masker.swift:966`.

On the current tree all four pass, and `MaskRereadTests` (32 tests) stays green. The pins do catch the main failure mode: deleting the guard block fails (a), (c) and (d), five assertions in total, while (b) still passes. Two weakenings are not caught. Dropping the `fresh.isEmpty` conjunct at `Sources/CheapshotCore/Mask/Masker.swift:957` passes all four. Dropping either under-floor pass-kind branch at `Sources/CheapshotCore/Mask/Masker.swift:958-959` also passes all four, measured for the plain branch. The banded path is out of scope by the test header (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:6-7`), so the phase 2 floor read and its `extra` boxes (`Sources/CheapshotCore/Mask/Masker.swift:924-926`) are not pinned here.

TLDR: the four pins fail if the floor guard is removed, but they do not fail if the `fresh.isEmpty` conjunct or one under-floor branch is weakened; the banded path is not covered.

## Correctness risks

1. Guard removal is caught. With the guard deleted, (a), (c) and (d) fail (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:90-100`, `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:125-143`, `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:151-173`); (b) passes because it never needs the floor (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:107-118`). The guard is `Sources/CheapshotCore/Mask/Masker.swift:957-961` and the refusal `Sources/CheapshotCore/Mask/Masker.swift:966`. Measured: 4 tests executed, 5 failures. That count follows from the code: (a) loses its expected throw and its call count, (c) its call count (round 1 still ends with nothing fresh, so `rounds == 1` holds), and (d) its expected throw and its call count.

2. The `fresh.isEmpty` conjunct is unpinned (`Sources/CheapshotCore/Mask/Masker.swift:957`). In every fixture where the floor runs, `fresh` is already empty (a at `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:87-89`, c at `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:122-124`, d at `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:147-150`), and (b) has no under-floor line at all (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:104-106`). Replacing `if fresh.isEmpty, sets.contains(...)` with `if sets.contains(...)` passes all four, measured. The overwrite is not lossy, because `freshBoxes` unions the same pass sets (`Sources/CheapshotCore/Mask/Masker.swift:945-948`); the change is an extra floor read and a possible spurious throw. The risk is behavioral: the floor read would then run on a round that already found fresh boxes, and a throwing floor would fail a mask that previously completed, because the floor's error propagates (`Sources/CheapshotCore/Mask/Masker.swift:960`, `Sources/CheapshotCore/Mask/Masker.swift:966`). No test pins that a fresh round with an under-floor line skips the floor.

3. The under-floor predicate's two OR branches are not individually pinned (`Sources/CheapshotCore/Mask/Masker.swift:957-959`). The scripted phantom is returned by both `layout` and `plain` (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:192-193`), so removing either branch leaves the condition true. Measured: deleting the `|| set.plain...` branch passes all four. The layout branch is symmetric for the same reason. The risk is that a line under the floor seen only in plain passes, or only in layout passes, stops triggering the guard with no test failing.

4. The confidence threshold is not pinned near the floor. The phantom is at confidence 0.1 (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:57`) against a floor of 0.3 (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:19`). The tests therefore distinguish `< 0.3` (`Sources/CheapshotCore/Mask/Masker.swift:958-959`) only from cutoffs at or below 0.1; any cutoff in (0.1, 0.3] behaves the same, for example 0.29. A line at 0.29 would be under the real floor and would catch a loosened predicate, but no fixture has one.

5. The banded path is not pinned by this PR. The test header says so (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:6-7`). Every fixture canvas is 720 px wide and at most 266 px tall (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:135-142`, the `oneColumn` lines at `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:49-61`), and `Bands.plan` returns empty for any height of 512 px or less (`Sources/CheapshotPortable/OCR/Bands.swift:18`, `:33-34`). So phase 2's floor read and its `extra` closure (`Sources/CheapshotCore/Mask/Masker.swift:924-926`, with `mainPage` at `Sources/CheapshotCore/Mask/Masker.swift:921-923`) never run here. A regression in the banded floor guard, including dropping the main-page boxes, is not caught by these four.

6. Test (c) pins a known gap rather than a contract. It asserts that `alpha` still shows (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:134-139`), which is the accepted empty-floor behavior documented at `Sources/CheapshotCore/Mask/Masker.swift:69-76`. The comment says to flip the assertion if CHE-152's gap closes (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:136`). That is deliberate, but the pin must move with the behavior or it will fail on a correct fix.

7. Test (d) hardcodes the refusal wording. It expects the exact string "after 3 rounds" (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:170`) while also comparing the call count to `Masker.maxRounds` (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:172`, `Sources/CheapshotCore/Mask/Masker.swift:53`). If `maxRounds` changes, the count assertion adapts but the wording assertion fails. Minor coupling, not a correctness defect.

## Test gaps

1. No fixture has a round with both fresh boxes and an under-floor line. (a), (c) and (d) have fresh empty when the floor runs (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:87-89`, `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:122-124`, `Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:147-150`), and (b) has no under-floor line (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:104-106`). This is the gap behind risk 2: the `fresh.isEmpty` conjunct at `Sources/CheapshotCore/Mask/Masker.swift:957` has no test that fails if it is dropped.

2. No line just below the floor. The only under-floor line is the phantom at 0.1 (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:57`); no fixture uses 0.29 or any confidence in (0.1, 0.3). The boundary at `Sources/CheapshotCore/Mask/Masker.swift:958-959` is therefore unpinned.

3. No plain-only phantom. The scripted phantom is returned by both pass kinds (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:192-193`), so the `plain` branch at `Sources/CheapshotCore/Mask/Masker.swift:959` has no test that fails if it is removed. Same for the layout branch at `Sources/CheapshotCore/Mask/Masker.swift:958`.

4. No banded fixture. The header admits it (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:6-7`), and `Bands.plan` is empty for every fixture (`Sources/CheapshotPortable/OCR/Bands.swift:33-34`). The phase 2 `floor` plus `extra` path at `Sources/CheapshotCore/Mask/Masker.swift:924-926` is untested by this PR.

5. No test that a floor-found box already inside paint is filtered. The floor lines in (d) sit at x 480, right of every painted line (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:147-148`), so no floor-read line ever falls inside paint. The `!paintedRects.contains(covered)` filter itself (`Sources/CheapshotCore/Mask/Masker.swift:947-948`) is shared with the passes and runs every round: the phantom's own low-confidence box inside the email paint is what it drops, which is why `fresh` is empty in (a), (c) and (d), so removing the filter would not go unnoticed. What is missing is a floor-read line inside paint, so a change that added floor boxes after the filter, or skipped it for `textOutput` boxes only, would still pass.

6. No test that the floor read receives the masked copy in (a) or (c). (d) proves it with `script.pixels.isBlack` on the previous floor line (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:161-165`), so the masked-copy argument at `Sources/CheapshotCore/Mask/Masker.swift:960` is pinned once, not for the throw and empty paths. This is minor because (d) covers the argument.

## Follow-ups

1. Add a fixture with a fresh box and an under-floor line in the same round, plus a throwing floor, to pin the `fresh.isEmpty` conjunct (`Sources/CheapshotCore/Mask/Masker.swift:957`). The test should assert the throwing closure is never called and the fresh box is painted.

2. Add a plain-only phantom and a 0.29-confidence line, to pin the `plain` branch and the threshold boundary (`Sources/CheapshotCore/Mask/Masker.swift:958-959`). A layout-only phantom covers the other branch.

3. Add a banded fixture whose height exceeds 512 px with a phantom, to exercise phase 2's floor read and `extra` boxes (`Sources/CheapshotCore/Mask/Masker.swift:924-926`). Assert the main-page boxes are added and painted.

4. Add a test where the floor read returns a line inside paint and assert it adds no box or round (`Sources/CheapshotCore/Mask/Masker.swift:947-948`).

5. Extract the fixtures copied from `MaskRereadTests` (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:9-11`; `Tests/CheapshotCoreTests/MaskRereadTests.swift:59-94`) into shared internal fixtures, or make the originals internal, so a fixture change cannot drift between the two suites.

6. Derive the expected refusal message from `Masker.maxRounds` (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:170`) instead of hardcoding "3", or assert only the prefix and the kind.

7. When CHE-152's empty-floor gap is closed, flip the `alpha` assertion in (c) (`Tests/CheapshotCoreTests/MaskFloorGuardPinTests.swift:134-139`).

## Verdict

sound with follow-ups

The PR does what it says for the primary failure mode: the four pins are green on the current tree, and deleting the floor guard fails three of them with five assertion failures. The two weakenings that survive all four are dropping the `fresh.isEmpty` conjunct and dropping one under-floor pass-kind branch, both measured; the banded `extra` path is explicitly out of scope. Since the change is tests only, none of these is a production defect. The follow-ups are coverage additions and one maintenance cleanup.
