# Review of PR #58: a 50 s per-request Vision deadline (CHE-135)

Advisory review of squash commit `08bc6f2`, merged. Nothing in this document ships code; no
source or test file was changed. Read the commit with `git log -p -1 08bc6f2`, the current tree at
`2b15cbe`, the tests the commit added, and the hook it depends on.

**Scope.** The deadline and cancellation path in `VisionGate`, the read budget in `OCR`, the
`VideoTranscriber` change, the tests added, and whether the change closes the hang described on
CHE-135.

**TLDR:** The 50 s per-request deadline and the 2 s cancel grace bound a hung Vision and fail the
read closed, so the CHE-135 hang is closed for one image, provided `cancel()` returns (untested
against real Vision) and the hung request starts early enough to abandon before the hook's watchdog. The follow-ups are a current-tree
collision between the 100 s read budget and the hook script's own 100 s watchdog, a shared gate
that can fail every later test after one abandoned request, and a few untested race branches.

## Summary

PR #58 adds `OCR.requestDeadline = 50` (OCR.swift:30) and `OCR.readBudget = 100` (OCR.swift:41),
routes every Vision request through `OCR.perform` (OCR.swift:217-223) and `OCR.bounded`
(OCR.swift:228-246), and adds `VisionGate` (VisionGate.swift:26-82). The gate runs the request on
its own thread, waits the deadline, calls `request.cancel()` (OCR.swift:220), waits a 2 s grace
(VisionGate.swift:31), and abandons the request if it still has not returned
(VisionGate.swift:75-80). A request that outlives the deadline throws `OCR.Failure` with
`timedOut` set (VisionGate.swift:72, 80; OCR.swift:12-24). A spent read budget throws
`outOfBudget` and is rethrown by the retry and the probe (OCR.swift:159, 182, 238-245). A timeout
in a region pass is rethrown (OCR.swift:96-98), and `VideoTranscriber` fails the run at the first
timed-out frame (VideoTranscriber.swift:50-54).

The hang described on CHE-135 was an unbounded `VNImageRequestHandler.perform` call. The commit
closes it for one image read. The worst case is the read budget plus one cancel grace, 102 s
(OCR.swift:32-41; VisionGate.swift:31). At the commit this sat under hooks.json's 120 s timeout
(plugin/hooks/hooks.json:10), and in the current tree the hook turns a binary timeout on an image
into a deny (plugin/hooks/cheapshot-read.sh:250-251, 568). A hung first request is cancelled
at its 50 s deadline and abandoned at 52 s, well before the hook. A hung later request is not
always that early: each request's deadline is `min(50, budget left)` (OCR.swift:234, 237), and
the budget counts OCR read time from `ReadBudget.init` (VisionGate.swift:95-98), not binary
time. A hang that starts after roughly budget - margin - 52 s of read time (about 38 s with a
10 s margin) is abandoned in the last margin before the budget, near 102 s at worst, and meets
the hook's limit once process start-up is added (Correctness risk 1).

The design is coherent: the deadline, the budget, the gate, and the error policies line up, and
the concurrency logic in `VisionGate.run` uses one lock order and one abandon handshake
(VisionGate.swift:50-58, 75-79) so exactly one side either takes the result or marks the request
abandoned. The late result is discarded (VisionGate.swift:74), and a stuck gate refuses new
requests at once (VisionGate.swift:46-48). The tests drive the gate and the budget with stubs
(VisionGateTests.swift, ReadBudgetTests.swift) and add the VideoTranscriber timeout cases
(VideoTranscriberTests.swift:64-93).

The budget arithmetic is pinned against the wrong ceiling in the current tree, and the shared
gate has a test-suite blast radius. Those are follow-ups, not a reason to revert.

## Correctness risks

1. **Read budget collides with the hook script's own budget (medium).** At `08bc6f2` the hook had
   no budget of its own; it relied on hooks.json's 120 s. A later commit, `f9899db` (CHE-144,
   #68), added `budget=100` to plugin/hooks/cheapshot-read.sh:51, with the watchdog killing the
   binary at 100 s from hook start (plugin/hooks/cheapshot-read.sh:56, 160-178). The binary's
   read budget is also 100 s, but its clock starts inside the OCR read, after process start
   (OCR.swift:41; VisionGate.swift:95-99), so it ends later than the hook's deadline. The hook
   therefore kills first. When the hook's watchdog fires, `bounded` returns 124 and the hook
   calls `out_of_time hook` (plugin/hooks/cheapshot-read.sh:568), which for an image falls through
   to the ask branch (plugin/hooks/cheapshot-read.sh:250, 266) instead of the deny branch.
   Failure scenario: a cold screenshot whose first pass takes 41 s, a region pass 30 s, and the
   retry 41 s, 112 s in total, each request under the 50 s deadline. The read budget is spent at
   about 100 s of binary time, which is after the hook's 100 s deadline. The hook kills the
   binary, reports `hook`, and the image Read is offered as raw pixels ("Send it anyway?") rather
   than denied. The ask on the hook's own budget is the CHE-144 design
   (plugin/hooks/cheapshot-read.sh:33-39, 241-248), so the gap is narrower than a broken deny: the
   binary's 100 s budget almost never fires first on an image, so `outOfBudget` rarely reaches
   the image deny in the hook (the hook's deadline is whole seconds and its watchdog checks once
   a second, plugin/hooks/cheapshot-read.sh:56, 162-175, so a binary that spends its budget a
   fraction of a second after the hook's deadline second can still exit first and be denied), and CHANGELOG.md:50 (written for #58, before #68: "the hook denies an
   image") and the comment at OCR.swift:35-38 are stale for that path. A hung first request is
   unaffected: it is cancelled at its 50 s deadline, abandoned at 52 s, and takes the deny path.
   A hung later request can hit the same collision. Its deadline is `min(50, budget left)`
   (OCR.swift:234, 237), so if the first pass succeeds in 49 s and the region pass or retry then
   hangs, it gets the full 50 s and is abandoned at 49 + 50 + 2 = 101 s of binary time, after
   the hook's watchdog has fired, and the image gets the ask.
   For a redaction tool the ask is weaker than the deny: one "yes" sends the raw pixels, where the
   image deny needs a terminal `cheapshot allow` (plugin/hooks/cheapshot-read.sh:245-247). That is
   why this risk is rated medium.

2. **TOCTOU on the stuck guard (low).** `VisionGate.run` checks `stuck == 0`
   (VisionGate.swift:46) and only later increments `stuckCount` when it abandons a request
   (VisionGate.swift:78). Two concurrent reads on `VisionGate.shared` (OCR.swift:218) can both
   pass the guard before either abandons, so both start a Vision request while one is being
   cancelled. The "no new request while stuck" intent (VisionGate.swift:8-11) is not atomic.
   Failure scenario: cheapshot-mcp handling two image reads at once while Vision is wedged. Both
   reads wait their own deadline and abandon, stacking two worker threads instead of one. It is
   still bounded and fails closed, so this is a resource and intent gap, not a hang.

3. **A permanently stuck gate disables OCR in a long-lived process (low to medium).** Once a
   request is abandoned, `stuckCount` stays 1 until the body returns (VisionGate.swift:56-58,
   77-79). If Vision never returns, every later OCR call throws at once (VisionGate.swift:46-48)
   until the process restarts. That is the intended fail-closed behavior and it is documented in
   CHANGELOG.md:50, but for cheapshot-mcp it means one wedge disables all image reads for the life
   of the server. The CLI exits after one read, so the CLI is unaffected.

4. **One abandoned request poisons the rest of the test process (medium for CI).** Public OCR
   entry points use the shared gate by default (OCR.swift:218), and PipelineTests drives real
   Vision through `Pipeline.readImage` (Pipeline.swift:231). If a real Vision request in one test
   hangs and is abandoned, `stuck` stays 1 and every later real-Vision test fails fast
   (VisionGate.swift:46-48) for as long as the abandoned request has not returned, which is the
   rest of the process if it never returns (the count clears when it does,
   VisionGate.swift:58). That is better than the 33-minute hang on
   CHE-135, but one hang now turns into a run of failures that look like separate bugs. The
   dedicated gate tests are insulated because they make their own gates
   (VisionGateTests.swift:53-55, 130-138), but the tests that use the product path are not:
   PipelineTests calls `Pipeline.readImage` (PipelineTests.swift:76, 151, 178, 185, 195), which
   reaches `perform` with no gate argument and so the `.shared` default (Pipeline.swift:231;
   OCR.swift:53, 218). The doc comment on `VisionGate.shared` (VisionGate.swift:27-28, "Tests make
   their own, so a stuck test request cannot block the next test") is stale for those tests.

5. **The budget is per image, not per invocation (low, acknowledged).** Each PDF page and video
   frame gets a fresh 100 s (OCR.swift:32-41; PDFSource.swift:125; VideoTranscriber.swift:37). A
   multi-page PDF can still outlast the hook, as CHANGELOG.md:50 says. The CHE-135 hang for one
   image is closed; the hook's watchdog is the outer limit for a multi-page read
   (plugin/hooks/cheapshot-read.sh:51-56), and it asks for a PDF
   (plugin/hooks/cheapshot-read.sh:262-267).

6. **A single slow region pass fails a read whose first pass succeeded (low).** `regionLines`
   rethrows any `timedOut` (OCR.swift:96-97), and the region call is inside `recognizeLayout`
   (OCR.swift:87). A 41 s first pass plus a 50 s region pass is 91 s, under the budget, but the
   region timeout fails the whole read and loses the first-pass text. The comment at
   OCR.swift:94-95 says this is deliberate (a wedged Vision would cost one deadline per run). It
   is a wider failure than the evidence requires, and it is not a redaction guard: an ordinary
   region error or a short replacement already keeps the first-pass lines (risk 10).

7. **Forced unwrap after the deadline wait (nit).** `box.result!.get()` (VisionGate.swift:68) is
   safe today because the worker stores the result before signalling `done`
   (VisionGate.swift:54-59) and the caller locks the box before reading (VisionGate.swift:67). A
   future edit that signals `done` from another path without setting `result` would trap.

8. **VideoTranscriber rethrows a foreign error type (nit).** The timeout is rethrown as
   `OCR.Failure` (VideoTranscriber.swift:53), not wrapped in `VideoTranscriber.Failure`
   (VideoTranscriber.swift:25-28). A caller that matches only `VideoTranscriber.Failure` will not
   catch a timeout.

9. **The cancel call is cross-thread by design (low).** `request.cancel()` runs on the caller
   thread (OCR.swift:220; VisionGate.swift:70) while the worker is inside `handler.perform`
   (OCR.swift:251). This relies on `VNRecognizeTextRequest.cancel()` being safe concurrently with
   `perform`. If `cancel()` returns but the request does not stop, the abandon path still bounds
   the read (VisionGate.swift:75-80) and the failure mode is a leaked thread. That bound only
   holds once `cancel()` returns: it runs synchronously on the caller (VisionGate.swift:70)
   before the grace wait (VisionGate.swift:74). If `cancel()` itself blocked behind the wedged
   worker, or crashed on a concurrent call, the caller would hang or exit on a signal before it
   reached the abandon path. Nothing shows that it does, but nothing tests it either (Test gap 3),
   so the "no hang" claim rests on this assumption.

10. **Region fallbacks keep corrected first-pass text (low, pre-existing).** When a region pass
    fails with an ordinary error (OCR.swift:97) or returns fewer lines than the run
    (OCR.swift:82-88), the run keeps its first-pass lines, which were read with language
    correction on (OCR.swift:57-59). A token in that run may come back "corrected" into words and
    slip past the redactor's patterns. This is outside the commit's change; it bounds what the
    timeout rethrow (risk 6) can claim for redaction.

## Test gaps

1. No test of two concurrent callers on one gate, so the TOCTOU at VisionGate.swift:46 is
   unexercised. The existing tests use one caller at a time, and the isolation test uses two
   separate gates (VisionGateTests.swift:130-138).

2. No test of the "finished between the grace wait and the lock" branch (VisionGate.swift:76).
   The abandon tests always take the abandon branch (VisionGateTests.swift:92-108); the window
   where the result arrives after the grace timeout but before the lock is not driven.

3. No test that a real `VNRecognizeTextRequest` stops on `cancel()`. Every gate test uses a stub
   body (VisionGateTests.swift:1-4), and the one test that makes a Vision type goes through a
   stuck gate that refuses before starting the request (VisionGateTests.swift:141-156). The real
   cancellation and the off-thread execution of `performUnbounded` (OCR.swift:250-271) are
   unverified.

4. `bounded`'s catch path (OCR.swift:238-243) is covered for a timeout with the budget spent (the
   cut deadline, ReadBudgetTests.swift:77-92) and for a timeout with budget left, which takes the
   `guard budget.remaining <= 0 else { throw error }` rethrow (ReadBudgetTests.swift:94-106).
   ReadBudgetTests also cover the post-success refusal (ReadBudgetTests.swift:56-65). What is
   missing is a body that throws its own, non-timeout error after the budget is spent.

5. The stuck-count wait cannot catch a negative count by itself. `waitUntilUnstuck` loops while
   `stuck > 0` (VisionGateTests.swift:42-49), so it returns on -1 too. The test still goes red
   on a double decrement: `testNoNewRequestStartsWhileOneIsStuck` then calls `gate.run` and
   expects 3 (VisionGateTests.swift:126), and `run` refuses unless `stuck == 0`
   (VisionGate.swift:46). What is missing is a direct assertion that the count is exactly 0.

6. The budget arithmetic is pinned against hooks.json's 120 s (VisionGateTests.swift:195-206,
   216-217), not against the hook script's own 100 s budget (plugin/hooks/cheapshot-read.sh:51).
   This is the test gap behind Correctness risk 1: `readBudget + cancelGrace` is 102 s, which
   passes `102 <= 120 - 10` but would fail any pin against the hook's 100 s. That pin needs a
   margin, not `readBudget + cancelGrace <= 100`, because the two clocks start at different
   times. The hook's deadline is `$(date +%s) + budget`, counted from hook start and floored to
   the second (plugin/hooks/cheapshot-read.sh:56), so the watchdog can fire up to 1 s before hook
   start plus 100 s, and its one-second poll (plugin/hooks/cheapshot-read.sh:162-175) gives no
   guaranteed slack. The binary's `ReadBudget` starts only inside the OCR read
   (VisionGate.swift:95-98), after the hook's own work, the process spawn and the image decode,
   and once it is spent the binary still has to redact, write its output and exit. A
   `readBudget` of 98 passes `98 + 2 <= 100` and still loses the race, so the image still gets
   the ask. The check has to be `readBudget + cancelGrace <= budget - margin`, with the margin
   stated, in the same way the hooks.json pin uses `hook - 10` (VisionGateTests.swift:217).

7. The VideoTranscriber timeout test fires on the second frame (VideoTranscriberTests.swift:64-78).
   No test covers a timeout on the first frame, before any frame is counted, though the code path
   is the same (VideoTranscriber.swift:49-54).

8. No test pins the default deadline and the default gate. `perform`'s defaults are
   `requestDeadline` and `.shared` (OCR.swift:218), but the tests always pass an explicit gate
   (VisionGateTests.swift:150; ReadBudgetTests.swift:34, 71, 85), so a future change to either
   default would not turn a test red.

## Follow-ups

1. **Reconcile the read budget with the hook script's own budget.** Recommended: lower
   `OCR.readBudget` to 85 s. The sum: 85 + 2 s grace = 87 s, which leaves 13 s of the hook's
   100 s. Up to 1 s of that goes to the floored deadline (plugin/hooks/cheapshot-read.sh:56), and
   the other 12 s has to cover the hook's work before the binary starts, binary startup and image
   decode, and the redaction, output and exit after Vision. That probably fits for one image.
   Pin it as `readBudget + cancelGrace <= budget - 10` (87 <= 90, 3 s spare), reading
   `budget=100` from plugin/hooks/cheapshot-read.sh:51 as well as the 120 from
   plugin/hooks/hooks.json:10, so a later change to either number turns the test red.
   The other option, raising the hook's budget to 102 s plus the same margin (112 s), leaves at
   most 8 s before Claude Code's 120 s kill for the TERM, the `sleep 1`, the KILL and the answer
   (plugin/hooks/cheapshot-read.sh:168-173), eating the room CHE-144 kept on purpose
   (plugin/hooks/cheapshot-read.sh:47-49); it only works if hooks.json's 120 s goes up too. The
   full chain to pin is `readBudget + cancelGrace + margin <= budget <= hooks.json timeout -
   kill room`. Neither option makes the slow read in risk 1's
   scenario (41 + 30 + 41 s) succeed: it fails either way. Lowering the budget only turns the
   ask into the image deny. This closes Correctness risk 1.

2. **Close the stuck-guard window from the moment of cancel.** Two healthy reads at t = 0 cannot
   be told from a wedge before any deadline fires, so concurrent admission should stay allowed;
   rejecting while another request is merely starting would fail healthy concurrent reads in
   cheapshot-mcp. The window worth closing is the deadline and grace: under the gate lock, count
   a request as suspect when `cancel()` is called (VisionGate.swift:70), move it to `stuckCount`
   at the abandon (VisionGate.swift:78) or clear it when it stops, and have the guard at
   VisionGate.swift:46 refuse while either count is nonzero. Serializing entry instead would make
   a second caller wait behind a hung first one for up to 52 s, so it needs a wait that counts
   against the second caller's own budget. This narrows Correctness risk 2.

3. **Decide the long-lived-process policy for a permanently stuck gate.** For cheapshot-mcp,
   either document that one wedge disables OCR until restart (VisionGate.swift:46-48), or retire
   the stuck gate for a fresh instance after a much longer interval, or exit the server. Do not
   zero `stuckCount` in place: the abandoned worker still decrements it when it returns
   (VisionGate.swift:58), which would leave -1 and refuse every later read, since the guard needs
   exactly 0 (VisionGate.swift:46), or would cancel out a newer abandon and hide a live wedge.
   This addresses Correctness risk 3.

4. **Isolate the shared gate in tests.** Inject a fresh gate instance into the real-Vision tests
   so one abandoned request cannot fail every later test in the process (OCR.swift:218;
   Pipeline.swift:231). A new instance, not a reset of `VisionGate.shared`'s count, for the
   reason in follow-up 3: a late worker then decrements only the gate it started on. The cost is
   that a process-wide Vision wedge is no longer refused fast, so N real-Vision tests can each
   wait up to 52 s and each leave a thread. Fix the stale comment on `VisionGate.shared`
   (VisionGate.swift:27-28) in the same change. This addresses Correctness risk 4.

5. **Add the missing race tests:** two concurrent callers on one gate, the finish-after-grace
   branch at VisionGate.swift:76, and a body error with a spent budget at OCR.swift:238-243.

6. **Consider a whole-invocation budget for multi-page PDFs and videos,** or state in the docs
   that the hook's watchdog is the outer limit for those
   (plugin/hooks/cheapshot-read.sh:51-56). This addresses Correctness risk 5.

7. **Reconsider whether a single slow region pass should fail the whole read**
   (OCR.swift:96-97). Keeping the first-pass lines would keep useful text. The code already does
   that on every other region failure: an ordinary error returns nil (OCR.swift:97) and a short
   replacement is skipped (OCR.swift:82-88), and both keep the corrected first-pass lines. Only a
   timeout is rethrown, and the comment gives cost as the reason, not redaction (OCR.swift:94-95).
   So treating the timeout the same way is a usefulness trade-off, not a move from fail-closed to
   fail-open. Any change would have to stop the remaining region passes after the first timeout,
   or a wedged Vision costs one deadline per run up to the budget. This addresses Correctness
   risk 6. The existing fallbacks carry their own redaction risk, listed as Correctness risk 10.

8. **Fix the two nits:** wrap the VideoTranscriber timeout in `VideoTranscriber.Failure`
   (VideoTranscriber.swift:53) if callers match that type, and replace the forced unwrap at
   VisionGate.swift:68 with a guarded read.

## Verdict

sound with follow-ups

The deadline and cancellation path do close the CHE-135 hang for one image: a hung first request
is cancelled at its 50 s deadline and abandoned at 52 s, the read fails, and the hook denies an
image (a hung later request can end past the hook's watchdog and get the ask, risk 1). This
assumes `request.cancel()` returns promptly when called during a wedged `perform`; that call is
untested against real Vision (risk 9, Test gap 3). The gate's
lock order and abandon handshake are correct, and the late result is discarded. The change is
safe to keep as merged. The follow-ups that matter are the current-tree collision between the
100 s read budget and the hook script's own 100 s watchdog (risk 1, created by the later #68), the
shared gate's test-suite blast radius (risk 4), and the missing race tests. None of them redacts
or paints less than main, and none reintroduces an unbounded wait, short of the untested
`cancel()` assumption in risk 9.
