# Test gaps: cheapshot-mcp source against its tests (CHE-570)

Read-only survey of `mcp/src` (4 files, 699 lines) against `mcp/test` (4 test files plus
`mcp/test/fake-bin/cheapshot`). No source or test file was changed. Coverage means the
test suite executes the line and asserts on its result; a helper reached only through a
caller is marked "indirect". Line numbers are from the current tree origin/main 6f0ac742 (a test-gap inventory, so there
is no reviewed commit).

## Summary

The suite is strong on the paths that guard redaction: `--raw` needs a person's opt-in
(`mcp/src/args.ts:37-42`), every paths read passes `--no-text-files` (`mcp/src/args.ts:119-125`),
and a dropped `--no-text-files` fails closed when the result is text-shaped
(`mcp/src/run.ts:40-46`). Those gates are exercised end to end in `mcp/test/server.test.ts`.

The gaps sit mostly on the failure side, not the redaction side:

- The three tool and resource handlers never see `runCheapshot` throw, because the suite
  always has a fake binary on PATH. Their `catch` blocks (`mcp/src/server.ts:108-109`,
  `mcp/src/server.ts:253-254`, `mcp/src/server.ts:311-313`) are dead in tests.
- Ledger failure reporting (`mcp/src/server.ts:256`, `mcp/src/server.ts:309`) is untested
  for the tool and the resource's non-zero exit.
- Two `--newest` error paths are untested (`mcp/src/server.ts:192`, `mcp/src/server.ts:193`).
- Several `run.ts` resource limits are untested: the 64 MiB output cap
  (`mcp/src/run.ts:166`, `mcp/src/run.ts:208`), a signal-only exit (`mcp/src/run.ts:209`),
  the `mkdtempSync` fallback (`mcp/src/run.ts:134`), and the process exit hooks
  (`mcp/src/run.ts:110-119`).
- Pure exported helpers (`parsePages`, `textShapedFiles`, `dropFlag`, `unknownOptionLine`,
  `OLD_BINARY_LINE`) have no direct unit test; they are reached only through other calls.
- `mcp/src/index.ts` is not imported by any test at all, so its bootstrap and its
  `connect` rejection (`mcp/src/index.ts:7-10`) are unverified.

Counts: 3 tool handlers, 1 resource, 4 exported arg builders, 3 exported server helpers,
6 exported run helpers. The `## Not covered` list below has 18 items, ranked by risk; the review struck item 8 (a
test already reaches it), so 17 stand.

## Covered

| Area | Source | Test evidence |
|---|---|---|
| `ocrArgs` defaults, raw, min_confidence, pages | `mcp/src/args.ts:104-133` | `mcp/test/args.test.ts:8-15` |
| `ocrArgs` newest with and without count | `mcp/src/args.ts:126-131` | `mcp/test/args.test.ts:17-20`, `:83` |
| `ocrArgs` needs paths or newest | `mcp/src/args.ts:107` | `mcp/test/args.test.ts:22-25`, `mcp/test/server.test.ts:82-87` |
| `parsePages` regex and hi<lo refusal (indirect) | `mcp/src/args.ts:79-85` | `mcp/test/args.test.ts:27-30` |
| page cap refusal on an explicit range | `mcp/src/args.ts:114-116` | `mcp/test/args.test.ts:118-124` |
| `assertNotOption` on paths and video path | `mcp/src/args.ts:91-93` | `mcp/test/args.test.ts:56-61`, `:86-89` |
| `assertAbsoluteDir` | `mcp/src/args.ts:97-102` | `mcp/test/args.test.ts:72-84` |
| `assertRawAllowed` via ocr and video | `mcp/src/args.ts:37-42` | `mcp/test/args.test.ts:92-106`, `mcp/test/server.test.ts:328-343` |
| `rawAllowed` with an explicit env | `mcp/src/args.ts:31-33` | `mcp/test/args.test.ts:99-100` |
| `--all-rules` on every read | `mcp/src/args.ts:48`, `:108`, `:138` | `mcp/test/args.test.ts:110-116` |
| `--no-text-files` placement | `mcp/src/args.ts:57`, `:125` | `mcp/test/args.test.ts:129-136` |
| `--via mcp` on every read | `mcp/src/args.ts:64-65`, `:108`, `:138` | `mcp/test/args.test.ts:140-146`, `mcp/test/server.test.ts:482-495` |
| `--session` one id per process | `mcp/src/args.ts:73-75`, `:108`, `:138` | `mcp/test/args.test.ts:152-160` |
| `videoArgs` defaults and flags | `mcp/src/args.ts:135-145` | `mcp/test/args.test.ts:32-36` |
| `ledgerArgs` days, by_mode, by_session | `mcp/src/args.ts:147-153` | `mcp/test/args.test.ts:38-47`, `mcp/test/ledger-by-session.test.ts:6-14` |
| `runCheapshot` success and non-zero exit | `mcp/src/run.ts:23-48` | `mcp/test/run.test.ts:17-29` |
| ENOENT with CHEAPSHOT_BIN and bare PATH | `mcp/src/run.ts:179-182` | `mcp/test/run.test.ts:31-50` |
| non-ENOENT spawn failure | `mcp/src/run.ts:185` | `mcp/test/run.test.ts:52-58` |
| droppable flags retried once each, and only on the exact error | `mcp/src/run.ts:30-36`, `:76-89`, `:92-94` | `mcp/test/run.test.ts:62-140`, `:193-209`, `:266-325` |
| text-shaped refusal after dropping `--no-text-files` | `mcp/src/run.ts:40-46`, `:53-63` | `mcp/test/run.test.ts:148-191`, `mcp/test/server.test.ts:454-468` |
| timeout, SIGTERM exit 0, ignored SIGTERM, child kill | `mcp/src/run.ts:155-171`, `:207` | `mcp/test/run.test.ts:211-261` |
| per-run private TMPDIR create and remove, spawn throw, failed spawn | `mcp/src/run.ts:134-146`, `:135-140` | `mcp/test/run.test.ts:341-443` |
| server version from package.json | `mcp/src/server.ts:17-19` | `mcp/test/server.test.ts:33-37` |
| tool and resource registration | `mcp/src/server.ts:159`, `:211`, `:233`, `:301` | `mcp/test/server.test.ts:39-45` |
| OCR happy path, structured payload | `mcp/src/server.ts:179-208` | `mcp/test/server.test.ts:47-59` |
| OCR pages on a PDF | `mcp/src/server.ts:185`, `:207` | `mcp/test/server.test.ts:61-67` |
| PDF over the page cap via paths and via newest | `mcp/src/server.ts:139-142`, `:194`, `:203` | `mcp/test/server.test.ts:69-80`, `:195-205` |
| `pdfTarget` symlink-to-PDF probe | `mcp/src/server.ts:8-12` | `mcp/test/server.test.ts:290-309` |
| `pdfTarget` catch for a path that does not exist | `mcp/src/server.ts:10` | `mcp/test/server.test.ts:304-305` (`plain.png` is never created, so `realpathSync` throws) |
| newest selection resolved to probed paths | `mcp/src/server.ts:187-196` | `mcp/test/server.test.ts:207-225` |
| partial failure and exit 2 in `runTool` | `mcp/src/server.ts:106-120` | `mcp/test/server.test.ts:227-252` |
| empty-image rules, raised floor, PDF empty | `mcp/src/server.ts:56-79`, `:85-99` | `mcp/test/server.test.ts:360-452` |
| video happy path and empty transcript | `mcp/src/server.ts:226-231` | `mcp/test/server.test.ts:101-109`, `:470-479` |
| ledger summary, modes, sessions, real-savings pair | `mcp/src/server.ts:251-298` | `mcp/test/server.test.ts:111-177`, `:516-564` |
| ledger resource happy path and non-JSON | `mcp/src/server.ts:301-316` | `mcp/test/server.test.ts:179-186`, `:260-270` |
| `quoteSessionId` escaping and round-trip | `mcp/src/server.ts:151-154` | `mcp/test/ledger-by-session.test.ts:16-28`, `mcp/test/server.test.ts:141-157` |

## Not covered

Ranked by risk. Each item names the source line and the test file that misses it, or the
grep that found no match.

1. **Binary-missing path in the OCR tool.** `mcp/src/server.ts:108-109` catches a
   `runCheapshot` throw and returns `errorResult`. `mcp/test/server.test.ts` never sets
   `CHEAPSHOT_BIN` to a missing path (its `before` hook at lines 26-29 only deletes it), so the catch never runs.
   Test idea: set `CHEAPSHOT_BIN=/nonexistent` and call `cheapshot_ocr`; assert `isError`
   and "not found".

2. **Binary-missing path in the ledger tool.** `mcp/src/server.ts:253-254`, same catch,
   same absence in `mcp/test/server.test.ts`. Test idea: missing `CHEAPSHOT_BIN` plus a
   `cheapshot_ledger` call; assert the error text names the binary.

3. **Binary-missing path in the ledger resource.** `mcp/src/server.ts:311-313` returns a
   JSON error object. `mcp/test/server.test.ts:260-270` covers only non-JSON stdout, not a
   throw. Test idea: read `cheapshot://ledger` with a missing binary; assert the JSON
   `error` names the binary.

4. **Ledger tool non-zero exit and non-JSON.** `mcp/src/server.ts:256` returns
   `errorResult(run.stderr.trim() || ...)`. No test hits it: grep `cheapshot exited`
   over `mcp/test` finds no match, and `mcp/test/server.test.ts` never sets `FAKE_EXIT`
   for the ledger tool. Test idea: `FAKE_EXIT=1` ledger call asserts the stderr line;
   `FAKE_RAW="not json"` asserts "cheapshot exited 0".

5. **Ledger resource non-zero exit.** `mcp/src/server.ts:309` builds
   `{"error": stderr}`. `mcp/test/server.test.ts:179-186` covers only success. Test idea:
   `FAKE_EXIT=1` then `readResource`; assert `JSON.parse(text).error` is the stderr line.

6. **Newest probe that printed no JSON.** `mcp/src/server.ts:192` returns
   "printed no JSON while listing". Grep `printed no JSON while listing` over `mcp/test`
   finds no match. Test idea: `FAKE_RAW="not json"` with a `newest` input; assert
   `isError` and the listing message.

7. **Newest probe that found no files.** `mcp/src/server.ts:193` returns
   "no image or PDF files found". Grep `no image or PDF` over `mcp/test` finds no match;
   the fake always answers with a file. Test idea: a fake mode that prints
   `{"results":[]}` for `--newest`; assert the empty-folder error.

8. **Struck in review: `pdfTarget` catch for a missing path is covered.** `mcp/src/server.ts:10`
   falls back to the name when `realpathSync` throws. `mcp/test/server.test.ts:304-305` passes
   `plain.png`, which the test never creates, and asserts no probe runs; the `/tmp/report.pdf`
   tests (`mcp/test/server.test.ts:311-324`) also probe by name unless that file happens to
   exist. Only a dangling symlink is not driven; no new test is needed.

9. **OCR probe failure catch.** `mcp/src/server.ts:206` wraps the probe calls. Tests
   never make `runCheapshot` throw inside the probe. Test idea: missing `CHEAPSHOT_BIN`
   plus a `.pdf` path; assert the catch's error result.

10. **64 MiB output cap.** `mcp/src/run.ts:166` sets `overflow` and
    `mcp/src/run.ts:208` reports it. Grep `MAX_OUTPUT` over `mcp/test` finds no match.
    Test idea: a fake mode printing more than 64 MiB; assert code 1 and "output passed
    67108864 bytes and was stopped".

11. **Signal-only exit with no timeout.** `mcp/src/run.ts:209` reports "was stopped by
    <signal>". Grep `was stopped by` over `mcp/test` finds no match; the timeout tests
    take the `timedOut` branch first (`mcp/test/run.test.ts:211-261`). Test idea: a fake
    mode that SIGKILLs itself; assert the stopped-by message.

12. **`mkdtempSync` fallback.** `mcp/src/run.ts:134` catches a failed mkdtemp and runs
    with the server TMPDIR. No test forces the failure. Test idea: set `TMPDIR` to a
    nonexistent path for the run; assert the read still succeeds and no folder is removed.

13. **Process exit and signal hooks.** `mcp/src/run.ts:110-119` kills live groups and
    sweeps live TMPDIRs on exit, SIGTERM, SIGINT and SIGHUP. No test kills the server
    process. Test idea: a child-process test that starts a run, sends SIGTERM, and asserts
    the child group and its TMPDIR are gone.

14. **`parsePages` lower bound.** `mcp/src/args.ts:84` refuses `lo < 1`. Tests cover the
    regex failure and `hi < lo` (`mcp/test/args.test.ts:27-30`) but never a zero lower bound
    (grep `pages: "0"` finds no match). Test idea: `pages: "0"` and `pages: "0-2"` both throw
    with the `N >= 1` message (`"1-0"` is the `hi < lo` case already covered by `"5-3"`).

15. **`textShapedFiles` edge shapes.** `mcp/src/run.ts:55` (non-JSON), `:57` (results
    not an array), `:60-61` (a null or non-object entry), and `:62` (unnamed file) are not
    reached at all: `mcp/test/run.test.ts:148-180` and `mcp/test/server.test.ts:454-468`
    reach `textShapedFiles` only with a well-formed payload of named object entries, and
    grep `textShapedFiles` over `mcp/test` finds no match. Test idea: a direct unit test over those four inputs.

16. **Droppable helpers have no direct test.** `mcp/src/run.ts:82-89` (`dropFlag`),
    `:92-94` (`unknownOptionLine`) and `:97` (`OLD_BINARY_LINE`) are exercised only
    through `runCheapshot`; grep those names over `mcp/test` finds no match. Test idea:
    unit-test `dropFlag` with the flag absent, twice in one argv, and a value-taking flag.

17. **`index.ts` bootstrap and connect rejection.** `mcp/src/index.ts:1-10`, including
    the `connect(...).catch` at `:7-10`, is never imported: grep `src/index` over
    `mcp/test` finds no match. Test idea: a child-process smoke test that runs
    `dist/src/index.js`, or export a `main(transport)` and unit-test the rejection path.

18. **Smaller uncovered branches.** `mcp/src/run.ts:138` (a failed TMPDIR removal
    retried by the exit sweep), `mcp/src/run.ts:175-176` (the `settled` guard in the
    error handler), and the default parameter of `rawAllowed` at `mcp/src/args.ts:31` have
    no test. The default is narrow: every caller passes `env` explicitly, and the
    `process.env` path that decides raw is covered end to end through `ocrArgs`'s own
    default (`mcp/src/args.ts:104`) by `mcp/test/server.test.ts:328-358`. Test idea: unit tests that force a failing `rmSync`,
    a double error/close event, and `rawAllowed()` with a set `CHEAPSHOT_ALLOW_RAW`.

## Follow-ups

Ordered by payoff per test added:

1. Add a missing-binary case to `mcp/test/server.test.ts` for all three handlers and the
   resource (items 1-3), plus the OCR probe catch (item 9). One setup, five assertions, and
   it covers the most user-visible failure mode: the server cannot find cheapshot.
2. Cover the ledger failure text and the resource non-zero exit (items 4-5). These are the
   messages a host shows when the ledger is unreadable, and they are currently asserted
   nowhere.
3. Add the two `--newest` error paths (items 6-7). This needs one new `FAKE_*` knob in
   `mcp/test/fake-bin/cheapshot` that answers `--newest` with empty or malformed JSON.
4. Add the output-cap and signal-exit cases (items 10-11). These need two new fake knobs:
   one that prints a large body, one that kills itself.
5. Add direct unit tests for `parsePages`, `textShapedFiles`, `dropFlag`,
   `unknownOptionLine` and `OLD_BINARY_LINE` (items 14-16). They are pure functions and
   cost little; they also pin the exact strings a host sees.
6. Add a child-process test for the exit hooks and a TMPDIR-failure test (items 12-13),
   then a bootstrap test for `index.ts` (item 17).
7. Leave item 18 for last: the branches are low risk. The `rawAllowed` default is not a
   redaction gap, since the raw decision from `process.env` is already pinned end to end
   (`mcp/test/server.test.ts:328-358`).

No gap found requires a source change to test; every item can be reached by an existing
export or a new `FAKE_*` env knob in the shared fake binary.
