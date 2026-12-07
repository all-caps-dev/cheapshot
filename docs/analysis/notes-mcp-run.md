# Notes: MCP run.ts process handling, timeouts and errors (CHE-663)

Advisory note, read-only. Scope is `mcp/src/run.ts`, `mcp/src/args.ts`, their callers
(`mcp/src/server.ts`, `mcp/src/index.ts`) and their tests. Line numbers were written against
a63fa96d and rechecked at e5a2ec19 (no `mcp/src` or `mcp/test/*.test.ts` line moved). No source or
test file was changed.

## Purpose

`run.ts` is the only place the MCP server starts the cheapshot binary. It resolves the
executable from `CHEAPSHOT_BIN` or `PATH` (`mcp/src/run.ts:122-123`), spawns it detached in its
own process group (`mcp/src/run.ts:145`), captures stdout and stderr (`mcp/src/run.ts:148-150`,
`:164-170`), and bounds each run with a timeout (`mcp/src/run.ts:14`, `:171`) and an output cap
(`mcp/src/run.ts:10`, `:164-168`). It returns a `RunResult` of `code`, `stdout` and `stderr`
(`mcp/src/run.ts:8`) and does not throw on a non-zero exit (`mcp/src/run.ts:20-22`). Only a
missing binary rejects (`mcp/src/run.ts:179-181`).

`runCheapshot` (`mcp/src/run.ts:23`) adds three behaviours on top of one spawn:

- a compatibility retry that drops a flag an older binary rejects with exit 2
  (`mcp/src/run.ts:26-36`, `:76-89`);
- a fail-closed check that refuses text-shaped output after `--no-text-files` was dropped
  (`mcp/src/run.ts:40-46`, `:53-63`);
- process cleanup for detached groups and private TMPDIRs, including an exit sweep
  (`mcp/src/run.ts:99-119`).

The callers are all in `server.ts`: `runTool` for OCR and video (`mcp/src/server.ts:106-120`),
the page-count probe (`mcp/src/server.ts:126-137`), the ledger tool (`mcp/src/server.ts:251-298`)
and the ledger resource (`mcp/src/server.ts:305-315`). `index.ts` starts the stdio server and
exits 1 if the transport rejects (`mcp/src/index.ts:5-10`).

`args.ts` is pure: each builder returns the argv for one call, so the guards that keep the
model's input from becoming a flag can be tested without a process (`mcp/src/args.ts:1`,
`:104-153`).

## Flow

1. **Argument building.** `ocrArgs` starts from `--json`, `--via mcp`, `--session <id>` and
   `--all-rules` (`mcp/src/args.ts:108`), then adds `--raw` only after the opt-in check
   (`mcp/src/args.ts:105`, `:37-42`), `--min-conf` (`mcp/src/args.ts:110`), and `--pages` after
   `parsePages` and the 20-page cap (`mcp/src/args.ts:111-118`, `:79-86`). A paths call adds
   `--no-text-files` and then the paths (`mcp/src/args.ts:119-125`); a `newest` call adds
   `--newest <absolute dir> [count]` instead (`mcp/src/args.ts:126-131`). Every path and the
   newest dir are refused if they start with `-` (`mcp/src/args.ts:91-93`, `:124`, `:128`), and
   the newest dir must be absolute (`mcp/src/args.ts:97-102`). No `--` end-of-options marker is
   sent, because older binaries reject it (`mcp/src/args.ts:122-124`). `videoArgs` follows the
   same base and adds `--video <path>` (`mcp/src/args.ts:135-145`). `ledgerArgs` is only
   `--ledger --json` plus `--days`, `--by-mode` and `--by-session` (`mcp/src/args.ts:147-153`);
   it carries no `--all-rules`, `--via` or `--session` (`mcp/test/args.test.ts:110-116`,
   `:140-146`, `:152-160`). The session id is minted once per server process
   (`mcp/src/args.ts:73-74`).

2. **Tool handler.** `cheapshot_ocr` builds the argv and returns any builder error as a tool
   error (`mcp/src/server.ts:180-181`). A call with `pages` goes straight to `runTool`
   (`mcp/src/server.ts:185`). Without `pages`, a `newest` selection is resolved through the probe
   to explicit paths, refused if the probe prints no JSON or finds nothing, and refused if any
   found file is over the page cap (`mcp/src/server.ts:187-195`). Each explicit `.pdf` path is
   probed through `pdfTarget`, which follows a symlink to its target (`mcp/src/server.ts:8-12`,
   `:197-204`). The real run then goes through `runTool` (`mcp/src/server.ts:207`).
   `cheapshot_video` does the same without a probe (`mcp/src/server.ts:226-230`).

3. **runCheapshot.** The first `runOnce` call runs the argv as built
   (`mcp/src/run.ts:24-25`). If it exits 2, the loop looks for a flag in `DROPPABLE` that is
   present in the current argv and whose exact unknown-option line is in stderr
   (`mcp/src/run.ts:30-33`, `:92-94`), drops that flag (`mcp/src/run.ts:34-35`, `:82-89`) and runs
   again. If the original argv had `--no-text-files` and the final argv does not, the run fails
   closed when any result is text-shaped (`mcp/src/run.ts:40-46`, `:53-63`). Otherwise the last
   result is returned (`mcp/src/run.ts:47`).

4. **runOnce.** The private TMPDIR is made first (`mcp/src/run.ts:133-134`), then passed as
   `TMPDIR` in the child environment (`mcp/src/run.ts:141`), and the child is spawned detached
   with stdin ignored and both output streams piped (`mcp/src/run.ts:145`). The pid joins
   `liveGroups` (`mcp/src/run.ts:147`). Both streams feed one `collect` closure that adds to a
   shared `size` counter (`mcp/src/run.ts:148-150`, `:164-168`). The timeout timer starts after
   spawn (`mcp/src/run.ts:171`) and calls `stopGroup`, which sends SIGTERM to the process group
   and schedules a SIGKILL after the grace period (`mcp/src/run.ts:155-163`). The `error` handler
   settles a spawn failure (`mcp/src/run.ts:172-186`); the `close` handler kills whatever is left
   in the group, removes the TMPDIR, and settles the result (`mcp/src/run.ts:187-211`). A
   module-level exit hook and signal handlers kill every group still in `liveGroups` and remove
   every TMPDIR still in `liveTmps` when the server shuts down (`mcp/src/run.ts:103-119`).

5. **Result shaping.** `runTool` catches a thrown `runCheapshot` and returns it as a tool error
   (`mcp/src/server.ts:108-109`). Exit 2 or a stdout that is not JSON becomes an error result
   carrying stderr (`mcp/src/server.ts:111-113`). Otherwise the payload is turned into text and
   `isError` is set when the exit is non-zero or an empty read failed
   (`mcp/src/server.ts:114-119`). The ledger tool requires exit 0 and JSON
   (`mcp/src/server.ts:255-256`) and builds its text from the payload
   (`mcp/src/server.ts:257-297`). The ledger resource returns an error object for a non-zero exit
   or non-JSON stdout and catches a thrown run (`mcp/src/server.ts:309-313`).

6. **Bootstrap.** `createServer` registers the three tools and the ledger resource
   (`mcp/src/server.ts:156-318`); `index.ts` connects it to stdio and exits 1 on a rejection
   (`mcp/src/index.ts:5-10`).

## Edge cases

- **Timeout.** The default is 10 minutes (`mcp/src/run.ts:14`), with a 5 second SIGTERM to
  SIGKILL grace (`mcp/src/run.ts:17`, `:159-163`). A timed-out run is forced to code 1 even when
  the binary traps SIGTERM and exits 0 (`mcp/src/run.ts:206-207`); the stderr line names the
  timeout in seconds (`mcp/src/run.ts:207`). The tests cover a plain timeout
  (`mcp/test/run.test.ts:211-218`), a child of the binary surviving the timeout
  (`mcp/test/run.test.ts:220-235`), a SIGTERM that exits 0 (`mcp/test/run.test.ts:237-247`), and
  a binary that ignores SIGTERM until SIGKILL (`mcp/test/run.test.ts:249-261`).
- **Output cap.** The cap is 64 MiB (`mcp/src/run.ts:10`), counted across stdout and stderr
  together (`mcp/src/run.ts:164-167`). The chunk that crosses the cap is not kept
  (`mcp/src/run.ts:166`), the group is stopped, and the result is code 1 with a line naming the
  cap (`mcp/src/run.ts:208`). The truncated stdout is then not JSON, so the server reports an
  error with stderr (`mcp/src/server.ts:111-113`). There is no test for the cap
  (`mcp/test/run.test.ts` has no `MAX_OUTPUT` case).
- **Signal-only exit.** An exit with a null code and no timeout becomes code 1 with
  `cheapshot was stopped by <signal>` (`mcp/src/run.ts:205`, `:209`). The timeout branch wins
  when both apply (`mcp/src/run.ts:207`). There is no test for the signal-only line.
- **Spawn failures.** A missing binary rejects with the path or `PATH` wording and the brew
  install line (`mcp/src/run.ts:18`, `:179-181`). Any other spawn error resolves code 1 with the
  message appended to stderr (`mcp/src/run.ts:184-185`). A spawn that throws before any event
  removes the TMPDIR and rethrows (`mcp/src/run.ts:143-146`). Tests cover the two ENOENT shapes
  (`mcp/test/run.test.ts:31-50`), EACCES (`mcp/test/run.test.ts:52-58`), a failed spawn with no
  TMPDIR left (`mcp/test/run.test.ts:427-434`) and a throw at spawn with no TMPDIR left
  (`mcp/test/run.test.ts:436-443`).
- **Compatibility retries.** Only exit 2 plus the exact `cheapshot: unknown option <flag>` line
  triggers a retry (`mcp/src/run.ts:30-33`, `:92-94`). The droppable set is `--all-rules`,
  `--no-text-files`, `--via` and `--session` (`mcp/src/run.ts:76`); `--via` and `--session` take
  a value, so the value is dropped with the flag (`mcp/src/run.ts:79`, `:82-89`). Each flag is
  dropped at most once, because after the drop it is no longer in the current argv
  (`mcp/src/run.ts:30-36`). Tests cover one drop (`mcp/test/run.test.ts:62-77`, `:103-118`,
  `:266-287`, `:310-325`), two drops in one call (`mcp/test/run.test.ts:120-140`), and no retry
  for an unknown flag the call did not pass (`mcp/test/run.test.ts:193-209`) or for a different
  exit 2 message (`mcp/test/run.test.ts:289-305`).
- **Text-shaped refusal.** The guard applies only when the call passed `--no-text-files` and the
  final argv no longer has it (`mcp/src/run.ts:40`). A result counts as text-shaped when it is
  not an object, or lacks `error`, `source`, `lines` and `ocr_status`
  (`mcp/src/run.ts:60-62`). A null entry also counts (`mcp/src/run.ts:60-61`). Non-JSON stdout
  yields no text-shaped files, because the server already reports it as an error
  (`mcp/src/run.ts:55`, `mcp/src/server.ts:111-113`). A refusal fails the whole run, empties
  stdout and appends one line per file (`mcp/src/run.ts:42-44`), so the file's text is never
  returned. Tests cover the refusal (`mcp/test/run.test.ts:148-161`,
  `mcp/test/server.test.ts:454-468`), image, PDF and error entries passing
  (`mcp/test/run.test.ts:163-180`), and a text-shaped result left alone when the flag was not
  dropped (`mcp/test/run.test.ts:182-191`). `videoArgs` never passes `--no-text-files`
  (`mcp/src/args.ts:135-145`), so the guard cannot fire for a video call.
- **Private TMPDIR.** Every run gets a fresh `mkdtempSync` folder under the system temp folder
  (`mcp/src/run.ts:134`), with removal on close or error (`mcp/src/run.ts:174`, `:198`). Removal
  uses `maxRetries` and a short delay so a dying ffmpeg cannot leave ENOTEMPTY
  (`mcp/src/run.ts:108-109`). A folder whose removal failed stays in `liveTmps` for the exit
  sweep (`mcp/src/run.ts:106`, `:112`, `:137-139`). If `mkdtempSync` fails, the run uses the
  server's own TMPDIR and nothing removes frames a SIGKILL leaves behind
  (`mcp/src/run.ts:131-134`, `:141`). Tests cover removal after a clean run, after a
  timeout kill, after a child outlives a timed-out binary, and after a crash
  (`mcp/test/run.test.ts:341-413`).
- **Process-group cleanup.** The group is killed on every `close` (`mcp/src/run.ts:193`), which
  covers a cheapshot that exits while ffmpeg still runs (`mcp/src/run.ts:187-192`). The exit
  hook uses SIGKILL with no grace, because the server exits right after
  (`mcp/src/run.ts:99-102`, `:111`). SIGTERM, SIGINT and SIGHUP handlers kill the groups and
  exit with 128 plus the signal number (`mcp/src/run.ts:117-119`). There is no test for the
  hooks themselves.
- **Probe asymmetry.** For a `newest` selection, a probe that prints no JSON is an error
  (`mcp/src/server.ts:191-192`). For an explicit PDF path, the same failure is skipped silently
  because the loop runs over `found ?? []` (`mcp/src/server.ts:202-203`), and the real run then
  proceeds without a `pages` argument (`mcp/src/server.ts:207`). A big PDF can therefore be read
  whole when the probe fails. The probe and the real run are separate processes
  (`mcp/src/server.ts:202`, `:207`), so a file that changes between them makes the cap advisory.
  Each explicit PDF path gets its own probe (`mcp/src/server.ts:202`). The probe passes
  `--no-ledger` and no `--via` or `--session`, so it writes no ledger line
  (`mcp/src/server.ts:127`, `mcp/src/args.ts:59-63`).
- **Fixed limits.** The tool schemas expose no timeout or output-cap input
  (`mcp/src/server.ts:168-177`, `:218-224`, `:245-249`). The probe, the ledger tool and the
  ledger resource all call `runCheapshot` without a timeout argument, so they use the 10 minute
  default (`mcp/src/server.ts:127`, `:253`, `:308`, `mcp/src/run.ts:23`).
- **Retry stacking.** Each retry is a fresh `runOnce` with its own timeout timer
  (`mcp/src/run.ts:30-36`, `:171`). With four droppable flags, one tool call can run the binary
  up to five times (`mcp/src/run.ts:23`, `:76`). A timed-out run is forced to code 1
  (`mcp/src/run.ts:207`), which ends the loop (`mcp/src/run.ts:30`), so only the last run can hit
  the timeout and its 5 second grace (`mcp/src/run.ts:14`, `:17`). The theoretical bound is still
  about 50 minutes, but only if each earlier run exits 2 just under the limit; an unknown-option
  rejection comes from argument parsing at startup, so in practice the retries add seconds. No
  outer deadline caps the sequence.
- **Concurrency.** The tracking sets are module level (`mcp/src/run.ts:103`, `:106`), each run
  gets its own pid and TMPDIR (`mcp/src/run.ts:134`, `:147`), and nothing serialises tool calls,
  so two calls can run at once without sharing state beyond the sets.
- **Caller-side failures.** A partial binary result keeps its payload and marks the tool result
  an error (`mcp/src/server.ts:114-119`); tests cover it (`mcp/test/server.test.ts:227-240`). An
  empty image result is judged by the OCR status rule (`mcp/src/server.ts:56-79`, `:85-99`),
  tested at `mcp/test/server.test.ts:378-452`. A usage error (exit 2) becomes an error result
  with stderr (`mcp/src/server.ts:111-113`, `mcp/test/server.test.ts:242-252`).

## Test coverage

The MCP suite has 91 tests: 26 in `mcp/test/run.test.ts`, 21 in `mcp/test/args.test.ts`, 41 in
`mcp/test/server.test.ts` and 3 in `mcp/test/ledger-by-session.test.ts` (counted from the
`test(` lines in those files).

Covered for the run path:

| Area | Source | Test evidence |
|---|---|---|
| Success and non-zero exit | `mcp/src/run.ts:23-48` | `mcp/test/run.test.ts:17-29` |
| ENOENT with `CHEAPSHOT_BIN` and bare `PATH` | `mcp/src/run.ts:179-181` | `mcp/test/run.test.ts:31-50` |
| Non-ENOENT spawn failure | `mcp/src/run.ts:184-185` | `mcp/test/run.test.ts:52-58` |
| Droppable flag retries, one and two flags | `mcp/src/run.ts:30-36`, `:76-89` | `mcp/test/run.test.ts:62-140`, `:266-325` |
| Text-shaped refusal after a drop | `mcp/src/run.ts:40-46`, `:53-63` | `mcp/test/run.test.ts:148-191`, `mcp/test/server.test.ts:454-468` |
| Timeout, SIGTERM exit 0, ignored SIGTERM, child kill | `mcp/src/run.ts:155-171`, `:207` | `mcp/test/run.test.ts:211-261` |
| Private TMPDIR create and remove, spawn throw, failed spawn | `mcp/src/run.ts:134-146` | `mcp/test/run.test.ts:341-443` |
| Argv guards: flag-shaped paths, absolute newest dir, page cap, raw opt-in, `--no-text-files` placement, `--via`, `--session` | `mcp/src/args.ts:37-42`, `:91-102`, `:104-153` | `mcp/test/args.test.ts:56-160` |
| Tool-level argv and error mapping | `mcp/src/server.ts:106-137`, `:179-230`, `:251-315` | `mcp/test/server.test.ts:39-186`, `:188-358`, `:482-564` |

Not covered, with the source each gap leaves untested:

- The 64 MiB output cap (`mcp/src/run.ts:10`, `:164-168`, `:208`). No `MAX_OUTPUT` case in
  `mcp/test/run.test.ts`.
- The signal-only exit line (`mcp/src/run.ts:205`, `:209`). No `was stopped by` case.
- The `mkdtempSync` fallback when the private folder cannot be made
  (`mcp/src/run.ts:131-134`, `:141-142`).
- The exit and signal hooks (`mcp/src/run.ts:103-119`). They run on the test process when the
  module is imported, but no test asserts what they kill or remove.
- Direct unit tests for `textShapedFiles` (`mcp/src/run.ts:53-63`), `dropFlag`
  (`mcp/src/run.ts:82-89`), `unknownOptionLine` (`mcp/src/run.ts:92-94`) and `OLD_BINARY_LINE`
  (`mcp/src/run.ts:97`). They are reached only through `runCheapshot`.
- The probe's failure branch for an explicit PDF path (`mcp/src/server.ts:202-203`); no test
  makes a probe print no JSON while the real run succeeds.
- `index.ts` bootstrap and its `connect` rejection (`mcp/src/index.ts:5-10`); no test imports
  the file.
- The retry loop's worst-case timing (`mcp/src/run.ts:30-36`, `:171`); tests use short timeouts
  and at most two drops.

## Follow-ups

Advisory only; none of these was fixed in this change.

1. **Fail open in the PDF probe.** An explicit PDF path whose probe prints no JSON skips the
   page-cap check and the real run reads the file without a `pages` range
   (`mcp/src/server.ts:202-203`, `:207`), while a `newest` probe failure is an error
   (`mcp/src/server.ts:191-192`). Treat a failed probe for a known PDF the same way, or run the
   real call with `--pages 1-20` as a backstop. Untested.
2. **No overall deadline across retries.** One tool call can spawn up to five runs, each with
   its own 10 minute timer (`mcp/src/run.ts:30-36`, `:14`, `:171`). A timeout ends the loop with
   code 1 (`mcp/src/run.ts:207`), so the stacking needs runs that exit 2 slowly, which an
   unknown-option rejection does not do. Low risk; a single deadline around the retry sequence
   would make the bound explicit. Untested.
3. **The 64 MiB cap is undocumented.** `mcp/README.md:35` names the 10 minute stop but not the
   output cap (`mcp/src/run.ts:10`, `:208`). Add one sentence to the README, or state both limits
   together. Also untested.
4. **Signal-only exits are untested.** The `cheapshot was stopped by <signal>` path
   (`mcp/src/run.ts:205`, `:209`) has no test; a fake binary that kills itself would cover it.
5. **The TMPDIR fallback is untested and leaves frames.** When `mkdtempSync` fails the run uses
   the shared TMPDIR (`mcp/src/run.ts:131-134`, `:141`), so a SIGKILL can leave ffmpeg frames
   behind with nothing to remove them. The comment accepts this; a test could pin the fallback.
6. **The exit hooks have no test.** `stopLiveGroups` (`mcp/src/run.ts:110-113`) and the signal
   handlers (`mcp/src/run.ts:117-119`) are registered at import (`mcp/src/run.ts:114`) and are
   never asserted. A test could spawn a long run and emit the hook directly.
7. **No timeout input.** The 10 minute limit is fixed and the tool schemas expose no way to ask
   for longer (`mcp/src/server.ts:168-177`, `:218-224`, `:245-249`), which matters for a long
   screen recording. An optional `timeout_s` input, or an environment override read once at
   startup, would keep the default while allowing a longer read.
8. **Pure helpers have no direct tests.** `textShapedFiles` (`mcp/src/run.ts:53-63`), `dropFlag`
   (`mcp/src/run.ts:82-89`), `unknownOptionLine` (`mcp/src/run.ts:92-94`) and `OLD_BINARY_LINE`
   (`mcp/src/run.ts:97`) are exported but only reached through other calls. Small unit tests
   would pin their edge shapes, such as a null result entry and a trailing value flag.
9. **The stdio bootstrap is untested.** `mcp/src/index.ts:5-10` is not imported by any test, so
   the `connect` rejection path is unverified.
10. **Probe and run are separate processes.** The page cap is checked against the probe's read
    and the real run reads the file again (`mcp/src/server.ts:202`, `:207`), so a file replaced
    between the two can exceed the cap. Low risk; worth a comment or a single-run design.
