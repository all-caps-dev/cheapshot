# Advisory review: PR #122, old-yardstick loss classifier in the banded mask differential (CHE-218)

Reviewed commit: `4ddc79fae2db5b4b0b737aeec6ac65042522cdc3`, "tests: fail mask differential losses that paint order does not explain (CHE-218) (#122)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It changes no source or test file. Line numbers below are at the reviewed commit `4ddc79f`. `Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift` is unchanged at origin/main `e6b98f94`, but `Tests/CheapshotCoreTests/MaskDifferentialTests.swift` is not: CHE-215 (#164, `5eab532b`) added lines above line 529, so at `e6b98f94` every line cited here from 529 on sits 107 lines lower (for example `:1129` is now `:1236`), and the `CHANGELOG.md:51` entry is now `CHANGELOG.md:66`. The code at the cited lines is otherwise unchanged. The builder ran one filtered test, `swift test --filter MaskDifferentialTests/testBandedDifferentialAgainstMain` (3,000 pages, seed 133, 168 s, passed), and its printed counts are used as evidence below; the morning review did not re-run it.

## Summary

PR #122 adds 703 lines to `Tests/CheapshotCoreTests/MaskDifferentialTests.swift` (and removes 11) and one line to `CHANGELOG.md:51`, all test-only. It changes the banded differential's treatment of the old yardstick, which is frozen main fed the branch's banded checked page, a read main never made. Before this, boxes that yardstick painted and the branch did not were printed only. Now each such box goes through `classifyLoss` (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:918-984`) and `judgeLoss` (`:1003-1012`): only `.orderDependent` is tolerated, and every other verdict increments `legacyUnexplained`, which `check` asserts is zero (`:1129`). Refusals where the branch returned are still printed only (`:1083-1091`).

The classifier is deliberately conservative. It replays each logged read through frozen main itself with and without the backstop (`:872-877`, `:888-896`), checks the original page whole (`:974-977`), rejects placeholder lines (`:978`), and re-reads the branch's own masked copy (`:989-998`). Every doubt becomes a failure, and fourteen unit tests pin the verdicts (`:1201-1396`).

On the question asked, I could not find a path that counts a real loss as `.orderDependent`. The risks below are all in the other direction, a false failure, plus one printed reason that is broader than what the code proves.

## Correctness risks

1. **The tag proves a necessary condition, not the causal claim in the comment.** The comment at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1059-1063` says a loss is let through only when "every match exists because paint brought apart lines together". `classifyLoss` (`:918-984`) proves that every match painting the box exists on the yardstick's painted reads and not on the original page, but it does not prove the branch's paint is why the branch missed the box. The branch's later rounds read a different source from the yardstick's: banded reads at `:550-565` versus the unbanded `ocr.layout` and `ocr.plain` that frozen `findBoxes` uses (`Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift:40-42`, source at `:556-557`). A loss caused by the banded read's own ordering, not by paint, is tagged `.orderDependent` the same way. The copy check (`:989-998`) and the original-page check (`:974-977`) still guard the outcome, so this mislabels the reason, it does not let a real loss through.

2. **`whole` is not exactly frozen main's first round.** `classifyLoss` builds the original-page check from `Layout.render(page)` and `[page, page.reversed()]` (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:974-977`), with every generator line. Frozen main's round 1 reads `ocr.layout` and `ocr.plain`, which drop the `small` lines (`:556-557`; `Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift:40-42`). On a banded page the textOutput half is identical, because both render the above-floor lines, and the per-read replay at `:979-982` covers the layout and plain paints, so the extra lines can only add failures: a `small` line that sits between a match's lines is never painted, so it already makes the match `.notPaintedBetween` (`:967`). On an unbanded page the legacy check runs before the unbanded branch (`:1064-1092` runs before `:1093-1100`), but there the yardstick reads exactly what main reads (`visible` drops `small` lines whenever the page has no bands, `:546-547`, and frozen main makes no floor read), and `check` asserts the branch equals main on those pages (`:1130`), so no old-yardstick loss reaches `whole` there. The comment at `:909-911` still describes `whole` as frozen main reading the original page whole, which is not exact on a banded page with `small` lines.

3. **`frozenPaints` models a logged checked read as a layout pass with no text output.** `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:872-877` passes `textOutput: []`, while frozen main's round 1 hands the same lines as `textOutput` (`Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift:86`, `:470`). Today the two coincide: both go through `readRendered` (`Frozen/MaskerMainCE8487D.swift:70-72`), and the checked read is already floor-filtered (`:553`), so the replay is exact. The function's own comment at `:868-871` calls it "a rendered read as the layout pass" and does not say the checked read is standing in for `textOutput`. If frozen's `boxes` ever gives `textOutput` its own reading, the replay would silently stop modelling round 1 while the original-page check at `:974-977` still did.

4. **The refusal side is printed only and never asserted.** `legacyThrewBranchReturned` is incremented at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1083` and `legacyThrewOrderDependent` is printed at `:604`, but `check` (`:1127-1136`) asserts neither. A real loss behind a refusal is visible only in the test output. The comment at `:1079-1080` says this is deliberate and matches the old behaviour, but it means the failure gate covers losses, not refusals.

5. **`lastRoundFresh` filters by pixel rather than by frozen's own fresh set.** `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1020-1028` keeps boxes whose centre is not black, while frozen's fresh filter drops boxes covered by earlier painted rects (`Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift:482-483`). A box whose centre is black is always inside a painted rect, so this filter is a subset of frozen's fresh set. Fewer boxes can only make the all-order-dependent count easier, and that count is printed only (`:1089`), so no failure depends on it.

6. **The smallest-window pruning can name a different match than frozen used.** `matches` skips a larger window when a smaller window already paints the target (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:839`). If the larger window is frozen's actual match and its lines, for example fence neighbours (`:718-721`), are consecutive on the original page, the tag rests on the smaller window instead. Since the smaller window paints the same target and is checked by `:959-973`, the verdict stays anchored to a real paint. No real loss is let through, but the reported reason can cite a window frozen did not use.

## Test gaps

1. **The classifier never runs on a real loss in CI.** The default arm (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1168-1170`, seed 133, 3,000 pages) printed `losses 0 (order-dependent 0, unexplained 0, verdicts [])` in the builder's run, so `judgeLoss` at `:1068-1077` never sees a lost box there. The only arm known to have losses is the opt-in 20,000-page arm (`:1172-1174`), and `CHANGELOG.md:51` says it now fails with 8 unexplained losses, so it is red whenever someone sets `CHEAPSHOT_LARGE_FUZZ=1`. The end-to-end classifier therefore has no green CI exercise; only the hand-built unit tests (`:1201-1396`) cover it.

2. **`lastRoundFresh` has no unit test.** The refusal path ran once on the default arm in the builder's run (`legacyThrewBranchReturned 1`, page 1778 in `CHANGELOG.md:51`) but printed `order-dependent 0` for refusals, and nothing asserts either number (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1089`, `:1127-1136`). The shape guards at `:1022-1025` for a refusal before any re-read, or a log that does not end in one layout plus two plain reads of one new image, are untested.

3. **`.unknownLine` is never asserted.** The verdict is declared at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:654` and returned at `:924`, `:930` and `:943`, but no fixture gives a box whose rect maps to zero or to more than one page line.

4. **`.backstop` is pinned only through `readVerdict`, not end to end.** The test at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1282-1291` calls `readVerdict` directly. A change to the loop at `:979-982` that skipped `readVerdict` would leave that test green while `classifyLoss` stopped returning `.backstop`.

5. **The refusal print and verdict dictionary formatting are untested.** `legacyVerdicts` is built at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1073` and printed through the description at `:600-604`, but nothing pins its shape or the refusal print at `:1090-1091`.

6. **A rendered fence match with more than one entry and four neighbours is not pinned.** The merged-neighbour model is at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:718-721`; the fence test at `:1369-1383` has one fence entry and takes the `.singleLine` path at `:960` instead.

## Follow-ups

1. **Triage the 8 unexplained losses on the opt-in arm.** `CHANGELOG.md:51` records pages 10661, 13131, 14502, 14780 and 16543, and says whether they hide anything the branch should hide is open. Until that is decided the arm fails by design and cannot be used as a green gate. Either keep the failure and record the expected 8 with their pages, or fix the branch and let the arm go green.

2. **Add a small integration test that seeds at least one old-yardstick loss through `bandedDifferential` or `judgeLoss`,** so CI exercises the classifier end to end without the 20,000-page arm. The 13131 page fixture at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1201-1208` is the natural seed.

3. **Add unit tests for `lastRoundFresh`'s nil shapes (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1022-1025`) and assert `legacyThrewBranchReturned` and `legacyThrewOrderDependent` in `check` (`:1127-1136`),** or state in the comment at `:1079-1080` that the refusal count is deliberately unasserted.

4. **Add the `.unknownLine` fixture and a `.backstop` fixture that goes through `classifyLoss`.** They are cheap and they pin the two verdicts that only `readVerdict` covers today.

5. **Correct the causal comment at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:1059-1063`, or add a check that the branch's round-1 paint is a superset of the yardstick's for the page.** The tag currently covers read-order differences, not only paint order, and the printed reason should say so.

6. **Note in the comment at `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:909-911` that `whole` is not frozen's round-1 read on `small` lines,** and that the per-read replay at `:979-982` is what covers those paints.

## Verdict

sound with follow-ups.

No real loss is counted as explained by paint order today: every paint frozen main makes is replayed through frozen main itself, the original page is checked whole, placeholder lines are rejected, and the branch's own copy is re-read before a box is tagged. The follow-ups are the untested refusal path, the classifier having no green CI exercise on a real loss, the open triage of the 8 opt-in losses, and a comment that claims more causality than the code proves.
