# Review: PR #265 (c5c7429f): warm Vision before PDFSourceTests' real reads (CHE-737)

Advisory review of merged PR #265, squash commit c5c7429f on main. Read only; no source file
was changed. Line numbers are anchored at this branch's base, origin/main 2fa5326 (no cited file changed
between df614ee7 and 2fa5326). One
later commit changed both helper files: ddfbbda4 (PR #266, CHE-738) added the stuck-gate latch
and the format-string fix to the CLI copy and reworded the core header, so the core copy's
merged header lines 4 to 6 are no longer verbatim. The code below the headers is unchanged
since the merge, and the merge's own two-file stat (`git show c5c7429f --stat`) still holds.

## Summary

The commit adds `Tests/CheapshotCoreTests/VisionWarmUp.swift` (58 lines) and one call to it in
`PDFSourceTests`' setUp (PDFSourceTests.swift:10), so the 27 `test` methods in that class
(setUp at PDFSourceTests.swift:9-13) start on a warmed Vision engine instead of spending a cold
model compile inside a read's own budget. `ensure()` waits for a free gate, evaluates the
once-per-process warm-up, then waits again (VisionWarmUp.swift:37-41). The warm-up runs
`WarmUp.run()` on the 60 s warm budget (VisionWarmUp.swift:27, `OCR.warmBudget` at
OCR.swift:80), which is larger than the 25 s user read budget a real read gets
(OCR.swift:48, request deadline OCR.swift:34). That is the whole fix: the compile spends the
60 s budget, the real reads keep their 25 s.

The change meets its goal and its three review rounds are visible in the shipped shape: the
error text stays out of the format string (VisionWarmUp.swift:30-32), a stuck gate stops the
waits after one timeout (VisionWarmUp.swift:47, :54), and the latch clears as soon as a setUp
sees the gate free (VisionWarmUp.swift:50). The merged header's two claims about the CLI copy
were both true at c5c7429f and are both closed now (What changed, below; see also Risks item 5). The risks below are the
residual serial cost of a one-try warm-up, the per-wedge 120 s charge, three different
cold-start figures across four places, and the comment-only drift between the two copies.

## What changed

1. `Tests/CheapshotCoreTests/VisionWarmUp.swift`, new, 58 lines, non-executable mode (`create mode
   100644` in `git show --summary c5c7429f`). It is a core-target copy of the CLI helper because SwiftPM test targets
   cannot share a source file (VisionWarmUp.swift:3-4). Shape: a lazy `Void` static that runs
   the warm-up once and prints either the elapsed seconds or the failure with the error kept
   out of the format string (VisionWarmUp.swift:24-34); `ensure()`, the two waits around that
   static (VisionWarmUp.swift:37-41); a `nonisolated(unsafe)` latch that holds while the gate
   stays stuck, with the single-thread note that makes the plain flag safe
   (VisionWarmUp.swift:46-47); and `waitForFreeGate()`, which clears the latch on a free
   sighting, returns at once while the latch holds, and otherwise polls
   `VisionGate.shared.stuck` every 0.5 s up to 120 s (VisionWarmUp.swift:49-57).
2. `Tests/CheapshotCoreTests/PDFSourceTests.swift`: one added line, `VisionWarmUp.ensure()`
   first in `setUpWithError` (PDFSourceTests.swift:10), before the temp dir is made
   (PDFSourceTests.swift:11-12). The class's first real read is
   `testFaithfulTextLayerStaysOnTheTextLane` (PDFSourceTests.swift:110), the test the merge
   message names as the one that timed out on every run.
3. Nothing else moved. The merge stat is two files, 59 insertions, no deletions: no source
   file, no test of the helper itself, no `Package.swift`, `Exports.swift` or
   `project.pbxproj`. `Package.swift` carries no test-parallel setting and CI's `swift test` step passes no
   `--parallel` (.github/workflows/ci.yml:86), so the single-thread note at
   VisionWarmUp.swift:46 is the only guard on the latch.

The two header claims, checked. At the merge the core header read "the CLI copy has neither
yet (a follow-up)" (c5c7429f, that file's lines 4 to 6), and both halves held: the CLI's
failure line then passed `\(error)` inside `String(format:)`, and its `waitForFreeGate` was a
single loop with no latch (both visible as the minus side of `git show ddfbbda4`).
ddfbbda4 closed them, the CLI now keeps the error out of the format string
(VisionWarmUp.swift:34-36, CLI) and carries the same latch and the same 120 s
(VisionWarmUp.swift:51, :58, CLI), and the core header says so (VisionWarmUp.swift:4-6).

## Risks

1. A refused warm-up is never retried in that process. `warmed` is a lazy `Void` static
   (VisionWarmUp.swift:24), so it is evaluated once whatever its result, and
   `WarmUp.run()` is refused outright while the gate is stuck (VisionGate.swift:46, the stuck
   count VisionGate.swift:34, :37). If the gate is still stuck when the first wait times out
   (VisionWarmUp.swift:54), that one try is the refusal. The later 26 setUps skip the warm-up
   because `warmed` is already spent (VisionWarmUp.swift:24, :39) and skip the wait because the
   latch holds (VisionWarmUp.swift:51). While the gate stays stuck each test fails at once with
   the gate's own error (VisionGate.swift:46-47); if the gate clears later, the first real read
   pays the cold compile on the 25 s read budget, the failure this PR exists to stop. The header states the intended shape (VisionWarmUp.swift:17-18), so this
   is a known, bounded residual: about 120 s of waiting plus 27 fast failures, and it only
   bites when a wedge is already live.
2. The 120 s charge is per wedge, not flat per process. The latch is set at
   VisionWarmUp.swift:54 and cleared the moment a setUp sees the gate free
   (VisionWarmUp.swift:50), so a gate that wedges, clears, and wedges again buys another full
   wait on each cycle. The worst case is n_wedges x 120 s, not 120 s. The latch is also per
   module: SwiftPM on macOS runs both test targets in one `cheapshotPackageTests` process, and
   each target's `VisionWarmUp` has its own `gaveUp` (VisionWarmUp.swift:47 core, :51 CLI), so a
   gate that stays stuck across the two targets charges 120 s once in each. It is still a hard
   improvement on the pre-latch bound the merge message computes, 27 setUps x 2 x 120 s, about
   108 minutes, and the free-sighting reset is what makes a later abandoned request get its
   wait at all (VisionWarmUp.swift:44-45).
3. Three cold-start figures in four places, none pinned to another. The core header says a cold compile
   took 25 s on 2026-12-08, with the cache-path and CriticalPurge evidence
   (VisionWarmUp.swift:7-10); the CLI header says a cold Vision takes 27 to 52 s and cites
   CHE-361 (VisionWarmUp.swift:3, CLI); the core budget test's own note says 25 to 41 s
   (WarmUpTests.swift:20), as does the `requestDeadline` doc (OCR.swift:30). The figures
   agree on the point that matters, that a cold start is at
   or past the 25 s read budget and inside the 60 s warm budget (the assertion pair
   WarmUpTests.swift:20-21), but no test or doc ties the numbers together, so a later
   re-measure can land in one file only.
4. The 120 s wait is a magic number in both copies while the budgets beside it are named
   constants. VisionWarmUp.swift:54 (core) and VisionWarmUp.swift:58 (CLI) each hardcode 120,
   against `OCR.readBudget` (OCR.swift:48) and `OCR.warmBudget` (OCR.swift:80). The relationship the
   design leans on, that the gate wait outranks the warm budget it follows
   (VisionWarmUp.swift:15-16), is asserted nowhere.
5. Comment-only drift between the copies. The two files' code blocks are byte-identical
   (VisionWarmUp.swift:19-58 core, :23-62 CLI; a plain `diff` of the two shows no code hunk),
   and every difference is prose:
   1. The title line: the core copy names its target and tags the ticket (VisionWarmUp.swift:1),
      the CLI copy names its target with no tag (VisionWarmUp.swift:1, CLI).
   2. The parity note, with "keep the two in step", exists only in the core copy
      (VisionWarmUp.swift:3-6); the CLI copy opens on evidence (VisionWarmUp.swift:3, CLI) and
      points back at the core copy only in its CHE-738 paragraph (VisionWarmUp.swift:17-18, CLI).
   3. The evidence differs by design: model-compile and cache detail in the core copy
      (VisionWarmUp.swift:6-13), the CHE-361 runner history in the CLI copy
      (VisionWarmUp.swift:3-10).
   4. The CLI copy carries the CHE-738 numbers as its own paragraph (VisionWarmUp.swift:17-22,
      CLI: run 48186555023, 8 tests at 240 s, 106 tests near 7 h, the 90-minute limit); the
      core copy folds the same rule into its parity sentence without them
      (VisionWarmUp.swift:4-6).
   5. The CLI copy notes the wait mirrors `OCRBandingTests`' setUp (VisionWarmUp.swift:14,
      CLI); the core copy's parallel sentence omits it (VisionWarmUp.swift:15-16).
   6. `ensure()`'s doc line differs: "on a user read's budget" (VisionWarmUp.swift:36) against
      "through the CLI" (VisionWarmUp.swift:40, CLI).
   7. The files differ in length for that reason only: 58 lines against 62.
   Item 3 is intended and item 6 is a fair per-target wording; items 2, 4 and 5 are the ones
   that make "keep the two in step" (VisionWarmUp.swift:4) hard to check, since a reader cannot
   tell which paragraph is meant to be duplicated.
6. Checked and not a risk: the ordering inside `ensure()` is right. The pre-warm wait exists
   because a stuck gate would spend the single try (VisionWarmUp.swift:38),
   the post-warm wait exists because a warm-up that outruns its own 60 s budget leaves its
   request behind (VisionWarmUp.swift:40, with the budgets at OCR.swift:80 and :48), and a
   failed warm-up is not a test failure (VisionWarmUp.swift:17-18). A warm-up that clears the
   gate on its own way out is seen by the next setUp's reset at VisionWarmUp.swift:50.
7. Checked and not a risk: only `PDFSourceTests` calls the helper in the core target
   (PDFSourceTests.swift:10), and nine CLI classes call theirs (ClipboardOutTests.swift:16,
   MaskTests.swift:15, RunnerTests.swift:23, PipelineParityTests.swift:26,
   RulesFlagsTests.swift:15, LedgerViaTests.swift:14, StripMetadataTests.swift:18,
   WarmTests.swift:12, ClipboardModeTests.swift:15), so within a target no class waits behind
   a duplicate warm-up. Slightly overstated in the headers: "once per process"
   (VisionWarmUp.swift:15) is once per target, because both targets share one test process and
   each has its own `warmed` static (VisionWarmUp.swift:24 core, :28 CLI); the second warm-up
   finds Vision already warm, so the extra cost is small.

## Test coverage

There is no test of the helper itself in either target. The 58 new lines are exercised only as
a side effect of the 27 `PDFSourceTests` methods they now precede
(the setUp call at PDFSourceTests.swift:10). The latch behaviour was checked by a throwaway probe, the
first `ensure()` at 120.0 s, the next at 0.00 s, and 120.0 s again after a free sighting, and
that probe is not in the tree (the ddfbbda4 commit message records it). So a regression in the
latch, the reset at VisionWarmUp.swift:50 or the 120 s bound at :54 is caught by CI wall-clock
only, which is the slowest possible signal and the one the fix exists to shorten.

What is covered nearby: the budget arithmetic is pinned, `warmBudget` equal to 60 and greater
than `readBudget` (WarmUpTests.swift:20-21), the warm `ReadBudget` total, deadline and nil
deadline (WarmUpTests.swift:27-31), the same total on the warm-up's gate
(WarmUpTests.swift:51), and the stale-request bound against `VisionGate.cancelGrace`
(WarmUpTests.swift:79). The CLI's `cheapshot warm` command has its own five tests
(WarmTests.swift:25, :38, :50, :57, :67). Nothing asserts that the two helper copies agree;
the parity note (VisionWarmUp.swift:3-4) is a comment, not an assertion.

The real proof of this change is CI: `test-core` should go from a first read that times out
on every run (VisionWarmUp.swift:11-13) to a warm first read. This review did not read those
CI runs, so that outcome rests on the merge message, not on a checked run.

## Follow-ups

1. Name the gate wait. Give the 120 s a constant next to `OCR.warmBudget` (OCR.swift:80) and
   use it in both copies (VisionWarmUp.swift:54 core, :58 CLI), so the ordering the
   headers describe (VisionWarmUp.swift:15-16) is one number rather than two literals.
2. Commit the latch probe as a test. Wedge `VisionGate.shared` with a fake body, call
   `ensure()` twice, assert the first waits and the second returns at once, then free the gate,
   call `ensure()` while it is free so the reset at VisionWarmUp.swift:50 runs, and assert a
   later wedge gets its wait again (the three states at VisionWarmUp.swift:50, :51, :54). Make the
   120 s wait injectable first (follow-up 1), or the test spends 240 s per run.
3. Put the cold-start figures in one place: 25 s (VisionWarmUp.swift:7-8), 27 to 52 s
   (VisionWarmUp.swift:3, CLI) and 25 to 41 s (WarmUpTests.swift:20, OCR.swift:30). One measured number with
   a dated note, the other two pointing at it.
4. Make "keep the two in step" checkable (VisionWarmUp.swift:4). Either mark the
   target-specific paragraphs in both headers, items 5.1, 5.3 and 5.6 of Risks, or move the
   shared facts, the parity sentence, the `ensure()` description and the latch note, to
   matching line positions so a plain `diff` of the two files shows only the intended
   paragraphs.
5. Decide whether other core classes that reach real Vision should call `ensure()`. Today
   `PDFSourceTests` is the only one in that target (PDFSourceTests.swift:10); if a later core
   class reads real Vision on a user budget, it needs the same call before its first read.
