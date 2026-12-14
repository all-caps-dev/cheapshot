# Notes: the Vision gate, the warm-up and `cheapshot warm`

Advisory note, 2026-12-07, on how Vision is bounded and warmed in cheapshot. Nothing here ships
code; no source or test file was changed. Every claim cites the tree at `e5a2ec19` (written at
`a63fa96d`; citations rechecked after the rebase).

Scope: `Sources/CheapshotCore/OCR/VisionGate.swift` (the gate and `ReadBudget`),
`Sources/CheapshotCore/OCR/WarmUp.swift` (the warm-up read), `Sources/CheapshotCLI/Warm.swift` (the
`warm` subcommand), the two plugin hooks that use them (`plugin/hooks/cheapshot-warm.sh`,
`plugin/hooks/cheapshot-read.sh`), and the tests that pin them.

**TLDR:** A Read-hook read is capped at 25 s across all of its Vision requests, under a 30 s hook
watchdog and a 120 s Claude Code hook timeout. `cheapshot warm` reads only bytes compiled into the
binary, under a 60 s budget, so it can never touch a user's image. The Read hook waits at most 20 s
for a running warm-up. The gate abandons a request that ignores cancel and then refuses every new
one until it returns. (Changed by CHE-815, 2026-12-12: the gate now refuses only after two
abandoned requests in a row, or with four abandoned requests still running; see the edge case
below.)

## Purpose

- `VNImageRequestHandler.perform` blocks its caller and has no time limit of its own. Before
  `VisionGate`, a hung Vision made a read wait forever, and the hook gave up at its own limit while
  the Read went ahead with the pixels (`Sources/CheapshotCore/OCR/VisionGate.swift:3-6`).
- `VisionGate` runs one request on its own thread, waits a fixed deadline, cancels once, waits a
  short grace, and fails the read when no answer comes (`VisionGate.swift:41-45`). The gate every
  product read uses is `VisionGate.shared` (`VisionGate.swift:29`); tests make their own so a stuck
  test request cannot block the next test (`VisionGate.swift:27-29`).
- `ReadBudget` exists so that every request in one read draws on one clock: first pass, region
  passes, probe, retry and its region passes (`VisionGate.swift:84-87`). A user read gets 25 s for
  the whole read and 25 s as the per-request deadline (`Sources/CheapshotCore/OCR/OCR.swift:48`,
  `OCR.swift:34`); a CLI or MCP read may raise both to at most 100 s with `CHEAPSHOT_READ_BUDGET`
  (`OCR.swift:50-69`, `VisionGate.swift:103-110`), which both hooks unset
  (`plugin/hooks/cheapshot-read.sh:63`, `plugin/hooks/cheapshot-warm.sh:44`). The 25 s hook read has to end before the hook's 30 s
  watchdog (`plugin/hooks/cheapshot-read.sh:59`)
  and that watchdog before Claude Code's 120 s hook timeout (`plugin/hooks/hooks.json:9-10`;
  `Tests/CheapshotCoreTests/VisionGateTests.swift:218-235`).
- The warm-up exists because a cold macOS Vision takes 25 to 41 s to answer, longer than the 25 s
  user budget, while a warm one takes 0.2 to 0.6 s (`Sources/CheapshotCore/OCR/WarmUp.swift:1-4`).
  `cheapshot warm` loads Vision's models by reading an image embedded in the binary, so it takes no
  path and no input and its longer 60 s budget can never reach a user's image (`WarmUp.swift:6-9`,
  `OCR.swift:71-80`).
- The plugin runs that warm-up in the background at session start and on prompts without images,
  so the read that matters usually finds Vision warm (`plugin/hooks/cheapshot-warm.sh:2-10`,
  `plugin/hooks/hooks.json:18-21`, `hooks.json:29-32`). The cold refusal in the Read hook stays as
  the backstop (`cheapshot-warm.sh:9-10`).

## Flow

1. `CLI.run` routes `warm` before the option parser when it is the first argument
   (`Sources/CheapshotCLI/Runner.swift:9`). `Warm.run` refuses any argument at all, including an
   empty one, with exit 2 and nothing read (`Sources/CheapshotCLI/Warm.swift:16-19`). On success it
   prints nothing and returns 0; a failed warm-up returns 3 (`Warm.swift:20-21`). Exit 3 is
   deliberate: the hook reads 3 as "this binary knows warm and it failed", and any other non-zero
   as an older binary without `warm` (`Warm.swift:5-9`).
2. `WarmUp.run()` calls the checked, banded layout read with `minConfidence: 0.3` on the built-in
   image (`WarmUp.swift:26-30`), so every model a real read uses gets loaded: whole pass, bands,
   region passes, the fast probe and any retry (`OCR.swift:273-283`, `OCR.swift:295-316`).
3. The warm-up's budget sets both `total` and `requestDeadline` to `OCR.warmBudget`, 60 s
   (`WarmUp.swift:17-21`, `OCR.swift:80`). Raising the per-request deadline is required: `perform`
   cuts every request to the smaller of its deadline and the remaining budget, so a 25 s request
   deadline would still stop a cold first pass (`WarmUp.swift:17-18`, `OCR.swift:426-429`, `OCR.swift:449`).
4. Every Vision request goes through `OCR.perform`, then `OCR.bounded`, then `gate.run`
   (`OCR.swift:420-432`, `OCR.swift:434-458`). `bounded` starts nothing once the budget is spent
   (`OCR.swift:446-447`), cuts the deadline to what is left (`OCR.swift:449`), refuses an answer
   that lands after the budget (`OCR.swift:456-457`), and reports any failure once the budget is
   spent as `outOfBudget` (`OCR.swift:450-455`).
5. Inside the gate: a worker thread named `cheapshot.ocr` at `.userInitiated` with an 8 MB stack
   runs the body (`VisionGate.swift:52-64`). The caller waits the deadline (`VisionGate.swift:66`),
   returns a value that finished in time (`VisionGate.swift:66-69`), otherwise calls cancel once
   (`VisionGate.swift:70`), waits the 2 s grace (`VisionGate.swift:31`, `VisionGate.swift:74`),
   and on expiry marks the box abandoned and increments the stuck count (`VisionGate.swift:75-80`).
   A stuck request's own thread decrements that count when it finally returns
   (`VisionGate.swift:55-59`).
6. The warm-up hook throttles to one run per 90 s through a stamp in a private 0700 folder
   (`cheapshot-warm.sh:60`, `cheapshot-warm.sh:61-77`). It exits at once for a prompt with a pasted
   image, a T3 attachment line, or a named image or PDF file (`cheapshot-warm.sh:48-55`), and when
   `CHEAPSHOT_NO_WARM=1`, `CHEAPSHOT_PASSTHROUGH=1` or no `cheapshot` is on PATH
   (`cheapshot-warm.sh:46-47`, `cheapshot-warm.sh:56`). The run is a detached background shell that
   writes `<pid> <start epoch>` to `warm.pid` first (`cheapshot-warm.sh:87-89`), runs
   `cheapshot warm` (`cheapshot-warm.sh:90`), removes the stamp on exit 3 or on a failed fallback
   (`cheapshot-warm.sh:93-94`), and removes `warm.pid` only if it still holds its own line
   (`cheapshot-warm.sh:96`).
7. The Read hook fixes its deadline before anything else (`cheapshot-read.sh:75-76`), then waits
   at most two thirds of the image budget, 20 s (`cheapshot-read.sh:87-88`), while `warm.pid` names
   a live pid started under `warm_stale`, 90 s (`cheapshot-read.sh:92`, `cheapshot-read.sh:971-982`).
   The wait runs in quarter-second sleeps (`cheapshot-read.sh:984-986`), only after the
   pass-through, allow and file-type exits, and before the PDF probe (`cheapshot-read.sh:964-969`,
   `cheapshot-read.sh:988-991`). It spends budget and never moves the deadline (`cheapshot-read.sh:80-81`).
8. Test suites warm once per process before real reads, on the same built-in image and 60 s budget,
   waiting for a free gate first and after (`Tests/CheapshotCLITests/VisionWarmUp.swift:19-43`).

## Edge cases

- **A request that ignores cancel.** It cannot be killed; its thread is abandoned and left to
  finish on its own, one thread per wedge in a long-lived app (`VisionGate.swift:8-11`). The gate
  then refuses every new request at once with "an earlier request never returned"
  (`VisionGate.swift:46-48`), which the tests check returns in under 2 s and starts nothing
  (`VisionGateTests.swift:111-127`). The refusal clears itself when the abandoned request returns
  (`VisionGate.swift:55-59`; `VisionGateTests.swift:105-107`).
  Changed by CHE-815 (2026-12-12; line numbers above are from `e5a2ec19`): one abandoned request no
  longer refuses the next. The gate refuses (`VisionGate.refusing`) only after `wedgeRun` (2)
  abandons in a row with one still out, or with `stuckCap` (4) abandoned requests still running.
  An answer in time ends the run, and so does the last request of that run returning (an older
  abandoned request still out does not keep it open). The refusal
  keeps the "an earlier request never returned, so no new one was started" wording the Read hook
  matches, with the reason in brackets after it, and is still a timeout. The test helpers wait on
  `refusing`, not `stuck`. Pinned in `VisionGateTests` (tests 5 to 5f and 7).
- **A request that stops when cancelled.** It is cancelled once, the read fails with the "stopped
  when cancelled" message, and it does not count as stuck (`VisionGate.swift:70-74`;
  `VisionGateTests.swift:72-89`). A request that ignores cancel gets the "did not stop" message and
  does count (`VisionGate.swift:80`; `VisionGateTests.swift:92-108`).
- **A value that arrives during the grace.** It is discarded, because the read is already late
  (`VisionGate.swift:73-74`; exercised by `VisionGateTests.swift:78-86`, where cancel releases the
  body and the grace wait still throws).
- **A value that lands between the grace wait and the lock.** The gate re-checks under the lock and
  throws the timeout instead of abandoning (`VisionGate.swift:76`).
- **Separate gates.** A stuck gate does not stop another (`VisionGate.swift:27-29`;
  `VisionGateTests.swift:130-138`). Product reads all share `VisionGate.shared`
  (`VisionGate.swift:29`), so one wedge blocks every read in that process until it returns.
- **A spent read budget.** No request starts and nothing is cancelled (`OCR.swift:446-447`;
  `Tests/CheapshotCoreTests/ReadBudgetTests.swift:67-75`). The message keeps the words the hook
  matches, up to "so it was stopped", then adds the remedy (`OCR.swift:439-445`;
  `ReadBudgetTests.swift:77-88`). A slow request is cut at the budget, not at its own longer
  deadline (`ReadBudgetTests.swift:90-105`). A plain request timeout with budget left is not
  `outOfBudget`, so the retry and the probe may swallow it (`ReadBudgetTests.swift:107-119`), but a
  budget spent in the retry or the probe fails the read (`ReadBudgetTests.swift:123-142`).
- **Warm-up image failures.** A built-in image that does not decode throws
  (`WarmUp.swift:35-37`); a read that finds no lines throws (`WarmUp.swift:38-40`;
  `Tests/CheapshotCoreTests/WarmUpTests.swift:61-65`); a read that throws propagates
  (`WarmUpTests.swift:67-70`). The bytes are pinned to `plugin/hooks/warm-up.png`, which is the
  same 240 x 40 image an older binary's fallback reads (`WarmUp.swift:6-9`,
  `WarmUpTests.swift:43-59`).
- **Warm CLI misuse.** Any argument, including `--json`, `--` or `""`, is exit 2 with nothing read
  and nothing warmed (`WarmTests.swift:25-36`), and the real entry point leaves no ledger line
  (`WarmTests.swift:38-48`). A failed warm-up is exit 3, not 1 or 2, because those two would send
  the hook to the older-binary fallback (`Warm.swift:5-9`; `WarmTests.swift:57-65`).
- **Budget arithmetic across scripts.** The warm-up (60 s budget plus 2 s cancel grace) must end
  before the pid file counts as stale at 90 s, and the pid file's age limit equals the throttle
  interval (`WarmUpTests.swift:72-80`; `OCR.swift:78-79`; `cheapshot-read.sh:89-92`). The user read
  (25 s plus 2 s grace) must end before the 30 s watchdog, which must fire before the 120 s hook
  timeout (`VisionGateTests.swift:218-235`). `warmBudget` has no environment override
  (`OCR.swift:79`). `readBudget` has one for CLI and MCP reads only: `CHEAPSHOT_READ_BUDGET` can
  raise it, never past 100 s (`OCR.swift:44-46`, `OCR.swift:50-69`), and both hooks unset it so
  neither the 30 s watchdog nor `warm_stale` can be outrun (`cheapshot-read.sh:60-63`,
  `cheapshot-warm.sh:41-44`; `Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:54`,
  `test-hook.sh:2121-2128`, `test-warm.sh:269-278`).
- **Hook throttle states.** A second prompt inside 90 s does not run (`cheapshot-warm.sh:68-74`;
  `plugin/tests/test-warm.sh:54-58`); a stamp older than 90 s, a future stamp, a garbage stamp, a
  leading-zero stamp, or an unwritable stamp all fall through to a run or a silent skip
  (`cheapshot-warm.sh:69-77`; `test-warm.sh:59-76`, `test-warm.sh:139-144`,
  `test-warm.sh:158-163`). A stamp folder that is a symlink or not owned by the user turns the
  warm-up off rather than writing through it (`cheapshot-warm.sh:63-65`; `test-warm.sh:170-176`).
  The hook always exits 0 and prints nothing (`cheapshot-warm.sh:3`, `cheapshot-warm.sh:98`;
  `test-warm.sh:114-125`).
- **Older binary fallback.** A binary that predates `warm` answers "no such file warm" with exit 1,
  which the hook treats as the fallback trigger and then runs `cheapshot --json --no-ledger` on the
  PNG from inside the 0700 folder, so `warm` can never be a user's file of that name
  (`cheapshot-warm.sh:29-32`, `cheapshot-warm.sh:91-95`; `test-warm.sh:215-229`). The exit-2 case
  has no branch: a hypothetical future binary that returns 2 would fall into the fallback read
  (`cheapshot-warm.sh:91-95`; `docs/analysis/review-PR-123.md` correctness risk 6).
- **warm.pid trust.** The Read hook trusts only a real folder it owns, a `<pid> <epoch>` line in
  plain digits, an epoch not in the future and under 90 s old, and a live pid
  (`cheapshot-read.sh:970-982`). No file, a dead pid, an old, malformed, leading-zero or future
  entry, or a linked folder means no wait (`plugin/tests/test-hook.sh:2081-2104`). A reused pid
  inside the window costs an unneeded wait, never a skipped redaction (`cheapshot-read.sh:968-969`).
- **Wait bounds.** The wait is capped at 20 s of the image budget and 20 s of the PDF budget, and
  the watchdog's deadline never moves (`cheapshot-read.sh:80-88`). The test hook budget of 6 s
  gives a 4 s cap (`cheapshot-read.sh:87`; `test-hook.sh:2045`, `test-hook.sh:2058-2065`,
  `test-hook.sh:2116-2118`). The wait ends as soon as the pid dies (`test-hook.sh:2066-2080`), and
  a PDF waits the same bound (`test-hook.sh:2105-2111`).
- **pid file ownership.** The background shell writes its own `$$`, which is the wrapper shell, not
  the warm-up it runs (`cheapshot-warm.sh:87-90`). A wrapper killed while the warm-up continues
  ends the Read's wait early (`docs/analysis/review-PR-123.md`, risk 2). A later run's entry is not
  removed by an earlier one (`cheapshot-warm.sh:96`; `test-warm.sh:260-267`).
- **Two hooks racing.** The throttle check and the stamp write are separate steps
  (`cheapshot-warm.sh:68-77`), so two sessions that both read an absent or stale stamp can both
  start a run; the later `warm.pid` write wins and the earlier run's cleanup is skipped
  (`docs/analysis/review-PR-123.md`, risk 3). Nothing tests this.
- **Warm-up during a stuck gate.** A warm-up that meets a stuck shared gate is refused at once, so
  `VisionWarmUp.ensure()` waits for a free gate before and after its one attempt
  (`VisionWarmUp.swift:32-36`).

## Test coverage

| Area | Tests | What they pin |
|---|---|---|
| Gate deadlines, cancel, abandonment, stuck refusal, gate isolation | `Tests/CheapshotCoreTests/VisionGateTests.swift:52-156` | Value returned uncancelled; body error rethrown; timeout and cancel; abandoned request counted and cleared; no new request while stuck; separate gates |
| OCR error policies around the gate | `VisionGateTests.swift:158-191` | Region-pass timeout rethrown; first-pass timeout fails; timed-out retry keeps the first answer |
| Three nested clocks | `VisionGateTests.swift:194-235` | 25 s budget plus grace under the 30 s watchdog, watchdog under the 120 s hook timeout; request deadline at most the read budget |
| Whole-read budget | `Tests/CheapshotCoreTests/ReadBudgetTests.swift:50-273`, `ReadBudgetEnvironmentTests.swift:9-72` | Budget shared across requests; spent budget starts and cancels nothing; message text; cut deadline; ordinary timeout versus `outOfBudget`; retry and probe; every read entry point takes a budget; `CHEAPSHOT_READ_BUDGET` only raises, CLI only, unset by the hook |
| Warm-up constants and image | `Tests/CheapshotCoreTests/WarmUpTests.swift:19-80` | 60 s warm budget distinct from 25 s; warm budget used for read and request; user read unchanged; built-in image only and 240 x 40; bytes equal to the plugin PNG; no lines fails; warm-up ends before the 90 s stale limit |
| Warm CLI | `Tests/CheapshotCLITests/WarmTests.swift:25-74` | Any argument is exit 2 with no read; CLI route leaves no ledger; silence and exit 0; failure exit 3; real warm-up reads the built-in image only |
| Test-suite warm-up helper | `Tests/CheapshotCLITests/VisionWarmUp.swift:19-43` | One warm-up per process, free gate before and after, failure is not a test failure |
| OCR caller pin | `Tests/CheapshotCoreTests/OCRCallerPinTests.swift:52` | `WarmUp.swift recognizeLayoutChecked banded` is an expected entry in the OCR caller table, so a new or changed caller fails |
| Warm hook, throttle, fallback, pid lifecycle | `plugin/tests/test-warm.sh:41-291` | Throttle states; prompt image and file skip; session start; fast return; failure stamp removal; no-warm and passthrough offs; unwritable and symlinked stamp folder; no binary; new and old binary paths; pid file content, folder mode, removal and takeover; `CHEAPSHOT_READ_BUDGET` unset for warm and fallback; hooks.json wiring |
| Read hook warm wait | `plugin/tests/test-hook.sh:2039-2119` | Wait bound and early exit; no file; stale, dead, malformed, leading-zero and future entries; linked folder; PDF bound; wait never extends the watchdog |

Not covered:

- The branch where a result lands between the grace wait and the lock (`VisionGate.swift:76`) has no
  direct test; it needs a result to arrive in that window.
- `OCRBandingTests.budget()`'s request deadline (100 s at
  `Tests/CheapshotCoreTests/OCRBandingTests.swift:52-56`) is not pinned by any test, so a
  regression to 25 s would only show on a cold macOS 27 run (`docs/analysis/review-PR-168.md`,
  follow-up 1).
- No test that a throttled warm-up writes no `warm.pid`; the call-count tests only show no run
  (`test-warm.sh:54-58`; `docs/analysis/review-PR-123.md`, test gap 7).
- No test that two hooks cannot start two warm-ups at once (see Edge cases).
- The real warm-up tests depend on the host's Vision (`WarmTests.swift:67-74`), and the gate tests
  make Vision types only where the gate refuses to start a request (`VisionGateTests.swift:1-4`).

## Follow-ups

1. **Make the warm-up start atomic.** Take a lock with `mkdir` or an `O_EXCL` stamp so two
   concurrent hooks cannot start two runs (`cheapshot-warm.sh:68-77`; `docs/analysis/review-PR-123.md`,
   follow-up 1). This closes the race and makes the pid file's single-writer assumption true.
2. **Make `warm.pid` name the warm-up, not the wrapper.** Write the child's pid rather than the
   shell's `$$`, or have the wrapper exec the binary, so a killed wrapper does not end a Read's wait
   while Vision is still loading (`cheapshot-warm.sh:87-90`; `docs/analysis/review-PR-123.md`,
   risk 2).
3. **Bound the Read's wait by something other than the wall clock.** The wait's only bound is
   `warm_until`, computed from `date +%s` (`cheapshot-read.sh:75`, `cheapshot-read.sh:88`,
   `cheapshot-read.sh:984`), so a reused pid plus a backward clock step of about 90 s for an image,
   or about 20 s for a PDF, can carry the hook past the 120 s hook timeout
   (`docs/analysis/review-PR-123.md`, TLDR and correctness risk 7).
4. **Pin `OCRBandingTests.budget()`.** Add an assertion that its request deadline is 100 s, for the
   reason in Test coverage (`docs/analysis/review-PR-168.md`, follow-up 1).
5. **Test that a throttled warm-up writes no pid file**, so a future change that writes it before
   the throttle cannot make Reads wait on nothing (`test-warm.sh:54-58`;
   `docs/analysis/review-PR-123.md`, test gap 7).
6. **Correct the hook comment about an older binary's budget.** `cheapshot-warm.sh:31` says the
   fallback runs "under that binary's 25 s budget"; that holds only for an unreleased build between
   CHE-201 and `warm`, while a released binary older than `warm` (0.6.6 and earlier) still has the
   old 100 s budget, so its fallback can finish a cold start (`docs/analysis/review-PR-123.md`,
   follow-up 5).
7. **Decide the exit-2 case for `cheapshot warm`.** The hook's `case` has no 2 branch
   (`cheapshot-warm.sh:91-95`), so a future binary that returns 2 would run the fallback read. No
   released binary can return 2 today, since `warm` with no arguments is always 0 or 3
   (`Warm.swift:16-21`).
8. **Consider honoring `CHEAPSHOT_NO_WARM` in `scripts/check-mask.sh`**, or document why that test
   script ignores it (`docs/analysis/review-PR-168.md`, follow-up 4).
