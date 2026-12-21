# Review: PR #266 (ddfbbda4): CLI VisionWarmUp stops waiting on a stuck gate (CHE-738)

Advisory review of merged PR #266, squash commit ddfbbda4 on main. Read only; no source file was
changed. Line numbers in the two VisionWarmUp.swift files are anchored at the commit's own tree
(`git show ddfbbda4:<path>`); a later commit, 4fe19c7a (PR #313), has since changed them. Citations
into OCR.swift and ci.yml, and the list of callers, were read on origin/main 53c6b837 when this
review was written; at ddfbbda4 the default gate is OCR.swift:427, `OCR.readBudget` :48,
`OCR.warmBudget` :80 and the `swift test` step ci.yml:63.

## Summary

The commit touches two test helpers, 23 insertions and 5 deletions, and no product code.
`Tests/CheapshotCLITests/VisionWarmUp.swift` gets the stuck-gate latch the core copy already had
(CHE-737) and the format-string fix: a `nonisolated(unsafe)` `gaveUp` flag (VisionWarmUp.swift:51,
CLI), a reset on a free sighting (VisionWarmUp.swift:54, CLI), a skip while the flag holds
(VisionWarmUp.swift:55, CLI), a set on a 120 s timeout (VisionWarmUp.swift:58, CLI), and a failure
print that interpolates the error outside `String(format:)` (VisionWarmUp.swift:34-36, CLI), so a
`%` in an error message cannot read a missing argument. `Tests/CheapshotCoreTests/VisionWarmUp.swift`
gets a three-line header reword that records the parity and names CHE-738 as the CLI copy's point
(VisionWarmUp.swift:4-6, core).

Goal met. The pre-fix behavior the header describes, 240 s in every later test's setUp while
`VisionGate.shared` stays stuck (VisionWarmUp.swift:17-22, CLI), becomes one 120 s charge per
latch holder, and later setUps in that target fail fast instead of sleeping. The change touches
no redaction or masking code, so it cannot hide less than main; every existing golden and mask
expectation is untouched.

## Findings

Advisory. Each names the state that produces the behavior.

1. **The reset fires only when a setUp samples a free gate, so a later wedge can go unwatched.**
   `waitForFreeGate()` reads `VisionGate.shared.stuck` once (VisionWarmUp.swift:54, CLI) and
   returns at once while `gaveUp` holds (VisionWarmUp.swift:55, CLI); the flag is set only on a
   timeout (VisionWarmUp.swift:58, CLI). State: the first wedge times out and latches; the
   abandoned request returns (stuck 0) and a new request wedges before any setUp runs. That setUp
   reads stuck > 0 at line 54, keeps the flag, and returns at line 55 without polling, so the new
   wedge never gets its 120 s wait and the tests behind it fail at once with the gate's own error
   ("an earlier request never returned", VisionGate.swift:46-47). The comment at
   VisionWarmUp.swift:49, CLI promises "a request abandoned later still gets its wait"; that holds
   only when a setUp samples the gate while it is free, not when it merely was free. A wedge is
   plausible from any test that reads through the default gate (OCR.swift:456, `.shared`), such as
   OCRBandingTests, which also waits on it (OCRBandingTests.swift:69). Impact: fast failure, no
   hang, and the latch stays correct for a gate that is stuck at every sample.

2. **Per-target latches leave one wedge at 240 s, not 120 s.** Both test targets build into one
   xctest bundle and run in one process (Package.swift:32-33; CI's step is `swift test` with no
   `--parallel`, .github/workflows/ci.yml:86), and each copy has its own `gaveUp`
   (VisionWarmUp.swift:51 CLI, VisionWarmUp.swift:47 core). State: one wedge on
   `VisionGate.shared`; the first target whose setUp sees it waits 120 s and latches, then the
   other target's first setUp waits another 120 s before latching. The CLI header's "later setUps
   stop waiting while the gate stays stuck" (VisionWarmUp.swift:17, CLI) is true within a target,
   not across the process, so one wedge can still charge 240 s once. That is bounded and far below
   the roughly 7 hours the header computes (VisionWarmUp.swift:21-22, CLI), but the header does not
   say the charge can double.

3. **The 120 s bound is wall clock, not monotonic.** The wait times with `Date()`
   (VisionWarmUp.swift:56, CLI) and compares `timeIntervalSince` (VisionWarmUp.swift:58, CLI).
   State: an NTP or manual clock step backward during the wait makes the elapsed value shrink, so
   the loop can run past 120 s of real time; a step forward ends it early and latches before a
   genuinely wedged request has had its full wait. The repo already avoids this in the budget
   clock, which uses `systemUptime` (VisionGate.swift:97-99, :105), so the pattern exists nearby.

4. **A refused warm-up is spent for the process, so a wedge that clears later still pays the cold
   compile.** `warmed` is a lazy `Void` static (VisionWarmUp.swift:28, CLI), so `WarmUp.run()` is
   tried once whatever the outcome, and `_ = warmed` (VisionWarmUp.swift:43, CLI) runs it after the
   pre-warm wait. State: the gate is stuck at the first setUp; the pre-warm wait times out and
   latches (VisionWarmUp.swift:58, CLI), so `WarmUp.run()` is refused outright
   (VisionGate.swift:46-47) and its one try is gone. If the gate clears later, the next setUp
   resets the latch (VisionWarmUp.swift:54, CLI) but `warmed` is already spent
   (VisionWarmUp.swift:28, CLI), so the first real read pays the cold model compile inside the 25 s
   user budget (`OCR.readBudget`, OCR.swift:53), the failure CHE-737 and CHE-738 exist to stop.
   This residual is inherited from the core copy and is documented only as "a warm-up that fails
   is not a test failure" (VisionWarmUp.swift:14-15, CLI); the commit brings it to the CLI target
   unchanged.

5. **The 120 s literal stays duplicated and unnamed.** The wait is hardcoded at
   VisionWarmUp.swift:58 (CLI) and VisionWarmUp.swift:54 (core) while the budgets beside it are
   named (`OCR.warmBudget` 60 at OCR.swift:85, `VisionGate.cancelGrace` 2 at VisionGate.swift:31).
   State: a later change to either budget leaves the wait at 120 s and nothing fails, because no
   test asserts that the gate wait outranks the warm-up it follows; that relationship is prose only
   (VisionWarmUp.swift:12-14, CLI).

Checked and not a finding: the format-string fix is correct and complete for this file (the success
line at VisionWarmUp.swift:32, CLI passes only a literal format and one number); the single-thread
note on the plain flag (VisionWarmUp.swift:50, CLI) holds for CI's serial `swift test`; and the
core header's two claims about the CLI copy (VisionWarmUp.swift:4-6, core) are true of the code
this commit leaves behind.

## Test coverage

The commit adds no test and changes none; both touched files are helpers, so every changed branch
is uncovered by a test that targets it:

- latch set on timeout: VisionWarmUp.swift:58, CLI
- latch skip: VisionWarmUp.swift:55, CLI
- latch reset on a free sighting: VisionWarmUp.swift:54, CLI
- failure print with an error text: VisionWarmUp.swift:34-36, CLI

What exercises the helper is indirect. At 53c6b837 eleven CLI test classes call
`VisionWarmUp.ensure()` in setUp (nine at ddfbbda4: ClipboardBlankFileTests and TextCostOfTests
came later) (PipelineParityTests.swift:26, MaskTests.swift:15, RunnerTests.swift:23,
RulesFlagsTests.swift:15, LedgerViaTests.swift:14, StripMetadataTests.swift:18, WarmTests.swift:12,
ClipboardModeTests.swift:15, ClipboardOutTests.swift:16, ClipboardBlankFileTests.swift:14,
TextCostOfTests.swift:188), and one core class does (PDFSourceTests.swift:10). All of them walk only
the free-gate path: no committed test wedges `VisionGate.shared`, because `VisionGateTests` makes
its own gates (`makeStuck` uses `VisionGate()`, VisionGateTests.swift:33-39). So line 54 runs only its
free-gate return, and the reset from a latched state, the skip at line 55 and the latch at line 58
are never entered by a test. `WarmUpTests` covers `WarmUp.run()` and the budgets
(WarmUpTests.swift:19-32), not the helper. The format fix is uncovered too: no test feeds an error
whose text contains a `%`.

The only evidence for the latch is the throwaway probe recorded in the commit message (first
`ensure()` 120.0 s, the next 0.00 s, 120.0 s again after a free sighting), which is not in the
tree. A regression in the reset, the skip or the 120 s bound is caught only by CI wall-clock, the
slowest signal and the one this fix exists to shorten.

## Verdict

Merged and meets its goal; low risk, test-only. Accept as is. The advisory items are the reset gap
(finding 1), the per-target 240 s charge (finding 2), the wall-clock bound (finding 3), the refused
warm-up residual (finding 4) and the unnamed constant (finding 5). Recommended follow-up: commit
the latch probe as a test, after making the 120 s injectable, so the wedge, skip and reset branches
have a fast signal instead of CI wall-clock.
