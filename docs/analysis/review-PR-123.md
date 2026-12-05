# Review of PR #123: a 60 s warm-up budget and a Read wait for a running warm-up (CHE-201, #109 follow-up)

Advisory review of squash commit `3544e93`, merged. Nothing in this document ships code; no source
or test file was changed. Read the commit with `git log -p -1 3544e93` and the current tree at
`e6b98f94`.

**Line numbers.** Every file:line below is at `3544e93` unless it says otherwise. On the current
tree (`e6b98f94`) the code under review is unchanged in substance, but it has moved:
`plugin/hooks/cheapshot-read.sh` lines after 119 sit 16 lower (CHE-253 added the link-target
lines), the warm-wait tests in `plugin/tests/test-hook.sh` sit 75 lower, and the CHANGELOG entry
for this commit is `CHANGELOG.md:77` (it is `CHANGELOG.md:62` at `3544e93`).

**Scope.** The new `cheapshot warm` subcommand (`Sources/CheapshotCLI/Warm.swift`,
`Sources/CheapshotCore/OCR/WarmUp.swift`, `OCR.warmBudget`), the `ReadBudget` request deadline
change, the `cheapshot-warm.sh` background run and its `warm.pid`, the Read hook's wait in
`plugin/hooks/cheapshot-read.sh`, and the tests the commit added. Focus: warm.pid races, whether a
Read can wait past the hook timeout, and what happens with a binary older than `warm`.

**TLDR:** The design is fail-safe on a steady clock. The wait is capped at 20 s inside the 30 s
image budget and never moves the hook's deadline; a stale, dead, malformed or linked pid file is
ignored; and an older binary falls back to the old PNG read. The one way past the 120 s hook
timeout is a reused pid plus a backward wall-clock step during the wait (about 90 s for an image,
only about 20 s for a PDF, whose 100 s deadline is wall-clock too), because the wait's only bound is
the wall clock (measured with a fake clock; theoretical in practice). The other
residual risks are latency: a reused pid costing an unneeded 20 s wait, a wrapper pid that dies
while the warm-up keeps running, and two hooks racing to start two warm-ups.

## Summary

The commit adds `cheapshot warm` (`Sources/CheapshotCLI/Warm.swift:15-22`), which reads only an
image compiled into the binary (`Sources/CheapshotCore/OCR/WarmUp.swift:15, 26-41`) under a 60 s
read and per-request budget (`Sources/CheapshotCore/OCR/OCR.swift:58`,
`Sources/CheapshotCore/OCR/WarmUp.swift:19-21`). A user read keeps 25 s (`OCR.swift:34, 47`,
`Sources/CheapshotCore/OCR/VisionGate.swift:98-107`). `CLI.run` routes `warm` before the option
parser when it is the first argument (`Sources/CheapshotCLI/Runner.swift:8-9`), so any further
argument is a usage error and nothing is read (`Warm.swift:16-19`). The warm-up hook runs
`cheapshot warm` from the private 0700 folder, writes `<pid> <start epoch>` to `warm.pid` while it
runs, removes that file only if it still holds its own line, falls back to
`cheapshot --json --no-ledger <png>` for a binary that does not know `warm`
(`plugin/hooks/cheapshot-warm.sh:83-93`), and removes the stamp on failure
(`cheapshot-warm.sh:89-90`). The Read hook waits in quarter-second sleeps while that pid is alive
and its line is under 90 s old, for at most two thirds of the image budget, 20 s
(`plugin/hooks/cheapshot-read.sh:79-84, 658-680`), after the file-type, pass-through and allow
exits and before the PDF probe (`cheapshot-read.sh:118, 451-453, 611, 682-683`). The deadline is
fixed before the wait (`cheapshot-read.sh:67-68`) and every later binary run is bounded by it
(`bounded`, `cheapshot-read.sh:209-231`), so the wait spends budget and never moves the deadline;
the 120 s hook timeout is unchanged (`plugin/hooks/hooks.json:10`).

The tests pin the constants and the cross-script numbers
(`Tests/CheapshotCoreTests/WarmUpTests.swift:19-32, 71-79`), the CLI exit codes and silence
(`Tests/CheapshotCLITests/WarmTests.swift:24-64`), the fallback and pid lifecycle
(`plugin/tests/test-warm.sh:207-267`), the wait's bound, early exit, skip cases and watchdog
interaction (`plugin/tests/test-hook.sh:1354-1434`), and the new OCR caller
(`Tests/CheapshotCoreTests/OCRCallerPinTests.swift:52`).

**Focus answer, warm.pid races.** The wait only trusts a real folder the user owns, a
`<pid> <epoch>` line in plain digits, an epoch that is not in the future and under 90 s old, and a
live pid (`cheapshot-read.sh:665-676`). A stale file, dead pid, malformed line, zero-led value or
linked folder ends the wait (`test-hook.sh:1401-1419`). A pid reused inside the 90 s window is the
one false positive: it costs up to 20 s of wait, and the read that follows is unchanged
(`cheapshot-read.sh:662-663`). The writer removes the file only when it still holds its own line,
so a later run's entry survives (`cheapshot-warm.sh:92`, `test-warm.sh:260-267`).

**Focus answer, Read wait against the hook timeout.** On a steady clock the wait cannot push a
Read past it. It is bounded by `warm_until` (`cheapshot-read.sh:80, 678`), at most 20 s plus one
sleep overshoot (`cheapshot-read.sh:679`), and the deadline stays at the 30 s image budget set
before it (`cheapshot-read.sh:68`; `bounded` at `cheapshot-read.sh:209-231`). A PDF waits the same
20 s, since `warm_wait` is computed before the PDF budget is chosen, and keeps its 100 s budget
(`cheapshot-read.sh:61, 79, 119`). `test-hook.sh:1427-1433` runs a slow read after a full wait and
checks that the image is denied inside the budget plus 3 s. The exception is a backward step of
the wall clock during the wait: see correctness risk 7.

**Focus answer, a binary older than warm.** The hook classifies by exit status: 0 is warm, 3 is a
failed warm-up, anything else is an older binary and gets the old read (`cheapshot-warm.sh:86-90`).
It runs from inside the private folder, so an older binary cannot read a user's file named `warm`
(`cheapshot-warm.sh:31-32, 84`). Every released binary older than `warm` (0.6.6 and earlier) also
predates the CHE-201 budget cut, which is still under "Unreleased": it reads with a 100 s budget
and a 50 s per-request deadline (`Sources/CheapshotCore/OCR/OCR.swift:30, 41` at `v0.6.6`), so its
fallback read can finish a cold start (25 to 41 s). The hook comment's "under that binary's 25 s
budget" (`cheapshot-warm.sh:31`) holds only for an unreleased build between CHE-201 and this
commit, where a cold start can stop the fallback half way. The Read hook's own problem with an old
binary, a user read that runs past the 30 s watchdog and is refused until Vision is warm, is the
documented update-together caveat (`CHANGELOG.md:60`).

## Correctness risks

1. **A reused pid costs a full 20 s wait.** `warm_running` checks only that the pid is alive
   (`cheapshot-read.sh:675`), so an unrelated process that reused the pid inside the 90 s window
   holds the Read for the whole wait. The commit names this cost (`cheapshot-read.sh:662-663`,
   `CHANGELOG.md:62`). It is bounded and the read still runs with about 10 s of budget
   (`cheapshot-read.sh:68, 73-74`), which fits a warm read (0.2 to 0.6 s); a cold one is stopped by
   the watchdog and denied with the timeout remedy (`cheapshot-read.sh:303-312`), so this is a
   latency risk, not a leak.

2. **The pid file names the wrapper shell, not the warm-up.** The write is `$$` from the `sh -c`
   (`cheapshot-warm.sh:85`), and the wrapper stays alive only while it runs `cheapshot warm` and,
   for an older binary, the fallback read. If the wrapper is killed while the child keeps running
   (SIGKILL from outside, a shell that exits on a signal), the Read hook sees a dead pid and stops
   waiting (`cheapshot-read.sh:675`) even though Vision is still loading. Rare, and the outcome is
   the pre-existing cold read, not a pass.

3. **Two hooks can start two warm-ups at once.** The throttle check and the stamp write are
   separate steps (`cheapshot-warm.sh:64-73`), so two sessions that both read an absent or stale
   stamp can both start a run. Both write `warm.pid`, the later write wins (`cheapshot-warm.sh:85`),
   and a Read waits only on the pid in the file (`cheapshot-read.sh:667-675`). If the later run ends
   first it removes the file (`cheapshot-warm.sh:92`), and the Read stops waiting while the earlier
   run still holds Vision. No correctness loss.

4. **A Read that will not use Vision can still pay the wait.** An image over the 40-band limit is
   refused inside the binary before any Vision request (`OCR.swift:79-82`), but the hook cannot
   know that before it calls the binary, so such a Read waits up to 20 s first. The PDF page-count
   probe is not in this class: it is itself an OCR read of page 1 (`cheapshot-read.sh:684-685`),
   which uses Vision on a scanned page, so waiting before it is the intended order. Latency only.

5. **`cheapshot warm` is matched on the first argument only.** `Runner.swift:8-9` routes any
   invocation whose first argument is exactly `warm`. `cheapshot warm` in a folder with a file named
   `warm` runs the warm-up, which `CHANGELOG.md:62` documents along with `cheapshot ./warm` still
   reading the file. `cheapshot --json warm` also reads the file as a path (measured on
   `e6b98f94`: `cheapshot: cannot read warm`, exit 1, no warm-up), which the changelog does not
   name. The hook runs a bare `cheapshot warm` (`cheapshot-warm.sh:86`), so the hook is unaffected.

6. **Exit status is the only version test.** Any code other than 0 or 3 triggers the fallback read
   (`cheapshot-warm.sh:87-90`). A future binary that returns another code for a real warm-up
   failure would get a second read instead of the stamp removal. Today `Warm.run` returns only 0,
   2 for an argument, and 3 for a failure (`Warm.swift:16-22`), and the hook passes no arguments,
   so 2 cannot occur.

7. **The wait's only bound is the wall clock.** The loop and the stale check both read
   `date +%s` (`cheapshot-read.sh:673-674, 678`). A backward step of the wall clock during the wait
   stretches it by the size of the step, as long as the step is no larger than the pid line's age
   (a larger step puts the epoch in the future and ends the wait, `cheapshot-read.sh:674`).
   Measured with the loop copied from `3544e93`, a fake `date` and the 6 s test budget (4 s wait):
   with a 20 s old pid line and a 10 s backward step 1 s in, the wait took 14 s instead of 4. The
   binary's own read budget is monotonic (`VisionGate.swift:96-97`), so it backstops the read after
   the wait, but nothing backstops the wait. With the real warm-up the stretch is harmless, since
   that run ends by 62 s after its start (`WarmUpTests.swift:71-79`) and the Read then proceeds.
   For an image, with a reused pid that stays alive, a line up to 89 s old and a backward step of
   roughly 90 s or more inside the 20 s window (the wait then lasts 20 s plus the step, and the read
   after it up to the 10 s left on the deadline), the hook can pass the 120 s timeout, and Claude
   Code then runs the Read raw. A PDF needs far less: it keeps the same 20 s wait (`warm_wait` is
   set from the image budget, `cheapshot-read.sh:79`) but its deadline is the wall-clock
   `start + 100` (`cheapshot-read.sh:119`), and the watchdog and the read budget both count down
   from `date +%s`. A backward step of about 20 s during the wait therefore lets a slow PDF read run
   past 120 s. The reused pid is still needed for the wait itself to stretch, but the step size that
   matters for a PDF is about 20 s, not 90 s. Both conditions together remain unlikely; these are the
   only paths found from the wait to a pass-through.

## Test gaps

1. **No test that a Read the hook does not OCR skips the wait.** The comment at
   `cheapshot-read.sh:658-659` claims it, and the exits are at `cheapshot-read.sh:118`,
   `451-453` and `611`, but `plugin/tests/test-hook.sh:1354-1434` only exercises image and PDF
   Reads. A pass-through, allow or non-image Read with a live `warm.pid` is untested.

2. **No test for the stale boundary itself.** `test-hook.sh:1406` uses 91 s; the code rejects a
   line exactly 90 s old too (`-lt`, `cheapshot-read.sh:674`). Minor.

3. **No test that a waiting Read follows a later run's pid.** `cheapshot-read.sh:678` re-reads the
   file every 0.25 s, and a later run can overwrite it (`cheapshot-warm.sh:85`). The takeover is
   tested only from the writer's side (`test-warm.sh:260-267`), not from a waiting Read's side.

4. **The older binary's working folder is not asserted.** `test-warm.sh:207-213` pins the
   working folder for the new binary; `test-warm.sh:215-222` checks only the two calls for the old
   one, not `.pwd`. Both runs share the one `cd` (`cheapshot-warm.sh:84`), so the gap is small, but
   the claim that an older binary's `warm` cannot name a user's file (`cheapshot-warm.sh:31-32`)
   rests on it.

5. **No test that exit 2 from `warm` is treated as an older binary.** `test-warm.sh:215-222`
   covers exit 1 and `test-warm.sh:231-238` covers exit 3; the catch-all at
   `cheapshot-warm.sh:87-90` has no exit-2 case.

6. **No test for a pid line with extra fields, or an entry that cannot be read.**
   `test-hook.sh:1406` covers a live pid started 91 s ago, a dead pid, a non-digit pid, no space,
   a zero-led epoch, a future epoch and an empty line, but not `"<pid> <epoch> extra"` or a
   directory named `warm.pid`. The code rejects both on reading (the extra field leaves a space in
   the epoch, `cheapshot-read.sh:672`; `cat` fails on a directory, `cheapshot-read.sh:667`).

7. **No test that a throttled warm-up writes no pid file.** The call-count tests imply no run
   (`test-warm.sh:54-57`), but the absence of `warm.pid` is not asserted after a throttled prompt.

8. **No test of the wait under a clock step.** Risk 7 has no test; the loop has no injectable
   clock, so one would need a fake `date` on `PATH` as in the measurement above.

## Follow-ups

1. **Make the warm-up start atomic.** Take a lock with `mkdir` or an `O_EXCL` stamp so two
   concurrent hooks cannot start two runs (`cheapshot-warm.sh:64-73`). This closes risk 3 and makes
   the pid file unambiguous.

2. **Make `warm.pid` resistant to pid reuse.** Store the process start time (`ps -o lstart=`) or a
   random token beside the pid and compare it in the Read hook (`cheapshot-read.sh:667-675`). This
   closes risk 1, and with it the precondition of risk 7, at the cost of one `ps` call.

3. **Bound the wait by a count of sleeps as well as the clock.** A loop counter capped at
   `warm_wait * 4` quarter-second sleeps (`cheapshot-read.sh:678-680`) holds the bound when the
   wall clock steps back, which POSIX sh cannot otherwise measure. This closes risk 7.

4. **Document `cheapshot --json warm`.** Say in the help text and the changelog that only a first
   argument of `warm` is the subcommand, and that a preceding option keeps `warm` as a path
   (`Runner.swift:8-9`, `CHANGELOG.md:62`).

5. **Correct the hook comment on the older binary's budget.** `cheapshot-warm.sh:31` says the
   fallback runs under "that binary's 25 s budget"; a released older binary has 100 s, so the
   fallback can finish a cold start. Only an unreleased build between CHE-201 and this commit has
   25 s.

6. **Note the old-plugin and new-binary case.** A new binary with a plugin from before this change
   gets the old warm-up hook, which reads the PNG under the new 25 s user budget, so a cold start
   can be stopped half way, and the old Read hook has no wait at all. Nothing leaks, but the
   update-together advice (`CHANGELOG.md:60`) covers only an old binary with a new plugin.

## Verdict

**Verdict: sound with follow-ups.** The wait is bounded inside the budget and cannot reach the
120 s hook timeout on a steady clock, the pid file fails safe on every malformed, stale or dead
entry, the fallback for an older binary preserves the old behaviour, and no path lets pixels
through because of the wait except the unlikely pairing of a reused pid and a backward clock step
(about 90 s for an image, about 20 s for a PDF; risk 7). The follow-ups are latency and robustness: a reused pid can cost an unneeded 20 s,
a killed wrapper can end the wait early, racing hooks can start two warm-ups, and the wait should
also count its sleeps. Add the missing skip-path tests before the next change to this hook.
