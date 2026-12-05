# Advisory review: PR #164, mask differential pins and the retried non-screenshot read (CHE-215)

Reviewed commit: `5eab532bf3bbca87a4dd3b51253ede607576db1c`, "tests: mask differential fails if the first-rerun counters grow, and covers retried non-screenshot reads (CHE-215) (#164)", 2026-12-04.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the current tree at origin/main `566127e3`. `git diff --stat 5eab532b 566127e3` on `Tests/CheapshotCoreTests/MaskDifferentialTests.swift`, `Sources/CheapshotCore/Mask/Masker.swift`, `Tests/CheapshotCoreTests/MaskGateTests.swift`, `Tests/CheapshotCoreTests/OCRRetryTests.swift` and `Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift` is empty, so the line numbers below hold at both; the morning review rechecked every citation against `e6b98f94`. It is a static read: no build or test was run for it.

## Summary

The commit is test-only. It adds a `scripted(retried:screenshotLike:)` factory (`Tests/CheapshotCoreTests/MaskDifferentialTests.swift:186-204`), keeps the differential's own arm warm and screenshot-like (`MaskDifferentialTests.swift:207`), pins `firstRerunLessThanBlankedMain` at 2 and `firstRerunReturnsAsHealthyMain` at 0 on seed 152 (`MaskDifferentialTests.swift:530-533`, `:537-539`), pins the large arm at 12 and 1 (`MaskDifferentialTests.swift:549-550`), and adds `testRetriedNonScreenshotCheckedRead` (`MaskDifferentialTests.swift:561-636`). The new test covers a retried, non-screenshot checked read that comes back empty and must refuse, a control where the same empty read is not retried and must return, a faint line under the floor whose warm passes still give boxes, an all-redacted page, and a page with text. No source file changed.

The pins are upper bounds on two advisory classes the differential already counted and printed; they do not change what counts as a loss. The retried case is the first in this file to set `retried: true`; the differential's own arm sets it false (`MaskDifferentialTests.swift:207`), so the mask loop otherwise never sees a retried read.

Focus answer: yes, these counters and retried-read checks can pass while masking regresses. The pins bound two `.result`-side classes only, the branch's refusal rate is not bounded, and the retried case covers five short, phantom-free, unbanded pages. The existing loss, level-1 and plain-equality assertions still catch a branch that paints less on a no-phantom page (`MaskDifferentialTests.swift:514-516`), so the gaps sit in the classes those assertions allow to differ.

## Correctness risks

1. **The pins do not bound the branch's refusal rate.** `phantomUnconfirmed` and `emptyUnconfirmed` are counted (`MaskDifferentialTests.swift:396`, `:493-494`) and printed (`MaskDifferentialTests.swift:317`, `:320`), but `check` only requires `emptyUnconfirmed > 0` (`MaskDifferentialTests.swift:522`); there is no upper bound on either count. On phantom pages a `.threw(.unconfirmed)` where main returned is allowed by design (`MaskDifferentialTests.swift:11`, `:396-397`), and `plainEqual == plain` (`MaskDifferentialTests.swift:516`) forces a return only on no-phantom pages. So a change that makes `mask` fail closed on many more phantom pages or blanked runs paints nothing, loses nothing, and passes every assertion. That is a real masking regression, images it used to mask are now refused, and the counters cannot see it.

2. **The two pins can also fail on a change that is not a regression.** `firstRerunLessThanBlankedMain` counts runs where the branch paints less than blanked main's degraded path (`MaskDifferentialTests.swift:462-468`). On no-phantom pages the branch is already held equal to main (`MaskDifferentialTests.swift:516`), so the count can move only on phantom pages. There a widening of the branch can only lower it, but a narrowing that still covers every box of main's healthy read (no loss) can stop covering a box blanked main painted and push the count past the pin. The pin is a drift detector, not a safety property (`MaskDifferentialTests.swift:510-513`, `:530-533`).

3. **`return XCTFail` skips the rest of the test after a re-freeze.** If `MaskerMainCE8487D` is re-frozen against current main, the case the comment names (`MaskDifferentialTests.swift:569-570`), and frozen main then refuses the blank page, the `guard` at `MaskDifferentialTests.swift:571-573` takes `return XCTFail(...)`, which exits `testRetriedNonScreenshotCheckedRead` and skips the control (`:577-584`), faint (`:590-599`), all-redacted (`:603-613`) and text (`:617-635`) cases. The comment says the re-freeze must expect `.threw(.unconfirmed, ...)`, but the early return would hide the other four cases rather than assert them.

4. **The retried case bypasses `OCR.checked`.** It builds the `CheckedLayout` directly with `retried: true` (`MaskDifferentialTests.swift:564`, `:592`, `:605`, `:619`) and `retried: false` (`:577`) through `Script.scripted` (`:186-191`). The retry decision itself is covered by `OCRRetryTests` (`Tests/CheapshotCoreTests/OCRRetryTests.swift:84-90`, `:298`) and the pure gate by `MaskGateTests` (`Tests/CheapshotCoreTests/MaskGateTests.swift:31-39`), but nothing joins the two: no test runs the real `OCR.checked` retry into the gate at `Sources/CheapshotCore/Mask/Masker.swift:883-885`. The mask half is covered: `Masker.mask` reads `checked.retried` only at that gate, and the blank case (`MaskDifferentialTests.swift:564-567`) with its not-retried control (`:577-584`) would fail if it stopped. The untested half is `OCRSource.vision`, whose `checked` is `OCR.recognizeLayoutChecked` (`Sources/CheapshotCore/Mask/Masker.swift:97`): a change there that dropped or renamed the flag on the way to the gate is caught by neither test file.

5. **The gate call site reads two statuses with the same boxes.** The branch checks both `checked.status` and `mainStatus` with `firstBoxes` (`Sources/CheapshotCore/Mask/Masker.swift:882-886`). The new test exercises the empty-checked, empty-boxes case (`MaskDifferentialTests.swift:564-568`) and the empty-checked, non-empty-boxes case (`:590-599`); the `.ok` status with empty boxes through the mask path is covered only by the differential's clean pages (`MaskDifferentialTests.swift:516`), not by this test. The gate's own definition is at `Sources/CheapshotCore/Mask/Masker.swift:667-669`.

## Test gaps

1. **No retried read on a phantom page.** The differential scripts phantoms (`MaskDifferentialTests.swift:348-356`) but its own arm sets `retried: false` (`MaskDifferentialTests.swift:207`), and the retried case's pages have no phantom (`:563`, `:591`, `:604`, `:618`). A regression that only shows when a retried read meets a phantom is untested.

2. **No retried read on a banded image.** Every retried page in the new test is short: `Self.canvas` takes its height from the lines (`MaskDifferentialTests.swift:135-142`), at most 66 px here, well under one band, so `banded` is false (`Sources/CheapshotCore/Mask/Masker.swift:867`). On such a page `mainShown` is the checked page (`:871`), so the gate's two calls (`:883-884`) see the same status. Only a banded image gives the second call its own status from `mainFloor`, and no retried read reaches it. Phase 1's `settle` (`:906-909`) does run on the retried pages that return; phase 2 (`:912-927`) never does, but `mask` reads `retried` nowhere after the gate, so the gate is the part a banded case would add.

3. **The large arm's 12 and 1 bound is never re-measured on a normal run.** `testLargeDifferentialAgainstMain` is skipped unless `CHEAPSHOT_LARGE_FUZZ=1` (`MaskDifferentialTests.swift:544`), so the cited values (`:545-550`) are not checked in the default suite. A regression that only appears at 20,000 pages is invisible unless the environment variable is set.

4. **The differential is a lower bound against a stale oracle.** Frozen main is ce8487d (`Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift:1-7`), behind current main 566127e3. A narrowing relative to later improvements, the banded phase, the floor round or CHE-209, that still paints at least ce8487d passes the differential. The pins cover only the two named classes (`MaskDifferentialTests.swift:514-533`).

5. **`firstRerunPhantomRedactedLossBlanked` stays unasserted.** The comment says it is printed, not asserted (`MaskDifferentialTests.swift:436-437`), and `check` asserts only the healthy count (`MaskDifferentialTests.swift:529`). A regression that grows the phantom `.redacted` losses against blanked main passes; that is intentional, since blanked main's degraded path marks lines its healthy read does not, but it is an unbounded class like risk 1 (`MaskDifferentialTests.swift:311`, `:451-454`).

6. **The retried case pins no count.** It asserts outcomes on five pages but does not assert rounds, floor reads, or box counts beyond non-emptiness (`MaskDifferentialTests.swift:598-599`, `:611-613`, `:629-635`). A change that adds a round or a box on these pages passes as long as the three comparison pages still equal frozen main (`:599`, `:613`, `:635`).

## Follow-ups

1. **Bound the refusal classes.** Add upper bounds on `phantomUnconfirmed` and `emptyUnconfirmed` measured on the same seed, the way the two `.result` classes are bounded (`MaskDifferentialTests.swift:530-533`), so a fail-closed regression shows as a failing count rather than a passing floor (`MaskDifferentialTests.swift:522`). This is the direct answer to the focus question.

2. **Add one retried case with a phantom and one on a tall banded image**, built from the existing `Script` factory (`MaskDifferentialTests.swift:186-204`), so `retried: true` reaches the gate on a phantom page and on a banded page, where the two gate calls can see different statuses. Keep the equality-to-frozen-main assertion where the pages allow it.

3. **Restructure the re-freeze guard** (`MaskDifferentialTests.swift:571-573`) so a frozen main that refuses the blank page asserts that refusal and still runs the other four cases, instead of returning out of the test.

4. **Join the retry to the gate in one test**, either by driving `OCR.checked` through `Masker.mask` with a stubbed `OCRSource` or by adding a `MaskGateTests` case that feeds the flag through `mask` rather than the pure function. This closes risk 4.

5. **Consider asserting `firstRerunPhantomRedactedLossBlanked` with a measured bound** rather than printing it (`MaskDifferentialTests.swift:436-437`), since it is a class that can grow silently.

6. **Record the measurement command in the comment.** The 2 and 0 and the 12 and 1 values cite the seed and page count (`MaskDifferentialTests.swift:537`, `:545-550`); a line naming the command that produced them, the filtered test plus `CHEAPSHOT_LARGE_FUZZ=1`, would let a later reader re-measure without guessing.

## Verdict

sound with follow-ups.

The change is test-only and does what its title says: it bounds the two first-rerun classes it names and adds the first retried, non-screenshot coverage to the mask loop. The existing loss, level-1 and plain-equality assertions still catch a branch that paints less on a no-phantom page, so the new pins do not weaken the safety rule. The follow-ups are real: the pins do not bound the branch's refusal rate, and the retried case covers only short, phantom-free, unbanded pages. Neither is a defect in this commit, but together they mean the counters and retried checks can pass while masking fails closed more often or regresses on a shape these pages do not build.
