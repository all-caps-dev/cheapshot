# Fake-bin inventory: plugin/tests and mcp/test

Read-only inventory of the fake `cheapshot` binaries under `plugin/tests/fake-bin` and
`mcp/test/fake-bin`, what each one stands in for, and the tests that call them. Every file in
both fake-bin folders and every test that references them was read for this report. Built against origin/main `a63fa96d`; line numbers below are as they are in the current tree, origin/main `e5a2ec19`, where #231 added the `FAKE_ENV_LOG` knob (three lines) to both copies.

## Summary

Two files exist, and they are byte-identical: `plugin/tests/fake-bin/cheapshot` and
`mcp/test/fake-bin/cheapshot`, 9871 bytes each at `e5a2ec19` (one git blob), mode 0755. Each stands in for the real
`cheapshot` CLI binary (the Swift package's built product, installed by
`brew install all-caps-dev/tap/cheapshot`). The stub never runs OCR. It prints canned JSON shaped like
the documented `--json` output and is steered entirely by `FAKE_*` environment variables.

TLDR: one fake binary kept as two identical copies serves two test suites; it fakes the CLI's
JSON, ledger, video and text output plus exit codes and timing, and the copies are pinned
identical by CI.

Consumers, by folder:

| Folder | Tests that call it |
|---|---|
| `plugin/tests/fake-bin` | `plugin/tests/test-hook.sh`, `plugin/tests/test-statusline.sh`, `plugin/tests/test-warm.sh` |
| `mcp/test/fake-bin` | `mcp/test/run.test.ts`, `mcp/test/server.test.ts` |

Identity is enforced by `scripts/check-plugin.sh:37`, which runs `cmp` on the two copies and is
part of the CI job (`sh plugin/tests/test-hook.sh` follows it). The comment at
`scripts/check-plugin.sh:35-36` records that the copies drifted once when only
`scripts/check-phase3.sh:11` checked them and no workflow ran that script.

The fake is test-only. `mcp/package.json` ships `dist/src` only, so `mcp/test/fake-bin` is not in
the npm tarball; the MCP tests resolve it from the checkout at `../../test/fake-bin` relative to
`dist/test` (`mcp/test/run.test.ts:8-9`, `mcp/test/server.test.ts:13-14`). `npm test` therefore
only works from a source checkout.

## Stubs

One row per fake-bin file.

| Path | Real command it replaces | Test that uses it |
|---|---|---|
| `plugin/tests/fake-bin/cheapshot` | `cheapshot` CLI binary, the Swift package product installed by `brew install all-caps-dev/tap/cheapshot` | `plugin/tests/test-hook.sh` (fake on PATH at line 30), `plugin/tests/test-statusline.sh` (fake set at line 6, on PATH from line 11), `plugin/tests/test-warm.sh` (line 7) |
| `mcp/test/fake-bin/cheapshot` | Same `cheapshot` CLI binary | `mcp/test/run.test.ts` (`CHEAPSHOT_BIN` at line 12), `mcp/test/server.test.ts` (fake-bin prepended to PATH in `before()`, line 28) |

### CLI surface the stub fakes

The script answers these argv shapes with fixed output (`plugin/tests/fake-bin/cheapshot:107-159`):

| Real invocation | What the stub prints |
|---|---|
| `cheapshot --version` | `FAKE_VERSION`, default `0.6.1` (lines 31, 109) |
| `cheapshot --json <image>` and the default branch | An image result for `/tmp/shot.png`: text `hello world` and `key [AWS_KEY]`, 1018 image tokens to 37 text tokens, two lines with bboxes (lines 96-100) |
| `cheapshot --json <name>.pdf` and the page probe | A PDF result for `/tmp/report.pdf` with `source.pages` from `FAKE_PAGES` (default 5) and one page entry (lines 101-106) |
| `cheapshot --json --newest <dir> <n>` | The PDF result when `FAKE_PAGES` is set, else the image result (lines 155-156) |
| `cheapshot --json --video <path>` | A video result for `/tmp/screen.mp4` with two segments and two frames (lines 148-152) |
| `cheapshot --ledger --json` | A fixed summary object, `saved 41200`, `percent 85`, `runs 31` (lines 141-145) |
| `cheapshot --ledger --json --by-mode` | The summary plus two mode rows (lines 136-140) |
| `cheapshot --ledger --json --by-session` | The summary plus four session rows: a tagged id, an untagged null, an id carrying a newline, and an id with NEL, U+2028 and U+202E (lines 131-135) |
| `--ledger` with both `--by-mode` and `--by-session` | The summary plus both arrays, one row each (lines 125-130) |
| `cheapshot allow <path>` | `cheapshot: allowed <path> for 5 minutes`, exit 0 (lines 110-111) |
| `cheapshot --text <file>` | The file itself with AWS key ids swapped for `[AWS_KEY]`, exit 0 unless `FAKE_TEXT_EXIT` is set (lines 53-57) |
| `cheapshot warm` | No special branch; the default image result (lines 157-158). `plugin/tests/test-warm.sh` uses its own inline stubs for the warm/old-binary paths (lines 184-205) |

### Environment knobs

The stub's header (`plugin/tests/fake-bin/cheapshot:1-28`) is the authoritative list. In short:
`FAKE_LOG` records argv, `FAKE_EXIT` and `FAKE_STDERR` force a failure, `FAKE_RAW` and
`FAKE_RAW_STDERR` replace stdout and add a stderr line, `FAKE_EMPTY_TEXT` and `FAKE_PARTIAL`
produce the legacy empty and partial-failure shapes, `FAKE_OLD`, `FAKE_NOTEXT`, `FAKE_NOSESSION`
and `FAKE_NOVIA` reject the flags added by later releases, `FAKE_SPLIT=1` adds the ledger split
fields (`FAKE_SPLIT=2` without `percent_real`), `FAKE_VERSION` sets the reported version, `FAKE_PAGES` sets the PDF page count,
`FAKE_SLEEP` and `FAKE_PIDS` model a slow read and record its pids, `FAKE_TERM_EXIT0` and
`FAKE_TERM_IGNORE` model signal handling, `FAKE_TEXT_EXIT` forces the `--text` branch's exit, and `FAKE_ENV_LOG` (added by #231, line 30) logs the `CHEAPSHOT_READ_BUDGET` value each call sees, which `plugin/tests/test-hook.sh:2124-2128` and `plugin/tests/test-warm.sh:273-278` use to prove the hooks never pass that budget on.

### Other stubs in the same tests, not in fake-bin

These are created inside the test files and are not part of this inventory, but they stand in
for the same real binary or for `jq`:

| Created in | What it fakes |
|---|---|
| `plugin/tests/test-warm.sh:184-205` | `cheapshot` binaries that know `warm` (`$ROOT/new`) and predate it (`$ROOT/old`) |
| `plugin/tests/test-hook.sh:1883-1891` | A `cheapshot` that prints a 3 MB canned file, to test oversized output |
| `plugin/tests/test-hook.sh:1859-1989` | `jq` binaries that fail on one specific filter, to test fail-closed paths |
| `mcp/test/run.test.ts:330-339` | A `cheapshot` stand-in that records its TMPDIR and leaves frames behind |

## Drift risks

1. **Copy drift.** The two fake-bin files must stay byte-identical. Editing one and forgetting
   the other fails `scripts/check-plugin.sh:37`. `scripts/check-phase3.sh:11` repeats the same
   `cmp` but no workflow runs that script, so `check-plugin.sh` is the only gate that fires.
2. **Shape drift against the real binary.** The canned JSON is hand-written, not generated from
   the Swift encoder. Fields added by later releases (`ocr_status`, `retried`,
   `screenshot_like`, `thin`, `saved_real`, `percent_real`, `sessions`) appear only where the
   stub or a `FAKE_RAW` payload adds them. A test that sets `FAKE_RAW` proves the consumer's
   handling of that shape, not the stub's fidelity to the real output.
3. **Version drift.** The default `FAKE_VERSION` is pinned at `0.6.1` (line 31), the first
   release whose `cheapshot mask` the hook names (header, lines 17-18). A real binary bump does not move the stub, so
   the suites can keep passing against old-shaped output. `mcp/test/server.test.ts:54` asserts
   `0.6.1` as "the shared fake's default", coupling that MCP test to the stub's default.
4. **Loose argv matching.** The stub branches on `case " $* "` substring patterns (lines 34-159)
   rather than a strict parser. A flag whose text contains another flag's text, or an unexpected
   ordering, can take the wrong branch where the real parser would reject it. The
   `--by-mode`/`--by-session` ordering is handled explicitly (line 126); the other flags are
   matched loosely.
5. **Redaction parity.** The `--text` branch only swaps the AWS key id pattern
   `AKIA[A-Z0-9]{16}` (line 56). The fake cannot prove the real redaction rule set; the real rules
   are tested in the Swift suite (`Tests/`), outside these suites. `scripts/check-mask.sh` runs the
   hook against the real binary only for `cheapshot mask` and the image deny path, not for `--text`.
6. **Environment leakage between tests.** `mcp/test/server.test.ts` prepends fake-bin to PATH in
   a `before()` hook (line 28) and deletes `CHEAPSHOT_BIN` once. Individual tests restore the
   `FAKE_*` variables they set in `finally` blocks, so a new test that forgets one leaves the
   next test with a fake failure, page count or argv log. `mcp/test/run.test.ts:11-15` resets
   only `FAKE_EXIT` and `FAKE_SLEEP` between tests, so any other knob set without cleanup leaks.
7. **Build-layout coupling.** The MCP tests find the stub through `../../test/fake-bin` relative
   to `dist/test`. A change to the TypeScript `outDir` or a different test runner working
   directory breaks resolution, and the npm package excludes the folder, so the path only exists
   in a checkout.
8. **Shell versus Swift.** The stub is POSIX `sh`. It models exit codes, signal behaviour and
   slow reads (`FAKE_SLEEP`, `FAKE_PIDS`, `FAKE_TERM_EXIT0`, `FAKE_TERM_IGNORE`) but not Vision
   timing, memory or decoding. Timing assertions therefore depend on the hook's own budget and
   the stub's sleep, not on real performance.
9. **Two consumers, one script.** The plugin hook treats `warm` and `--note-passthrough` calls
   specially; the MCP server treats `--ledger` and `--via` specially. A change made for one
   suite can break the other, and the identical-copy rule makes that break immediate.

## Follow-ups

1. Generate the canned JSON from recorded real-binary output, one fixture per subcommand,
   instead of hand-written heredocs. Alternatively, add an opt-in test that runs the real binary
   when it is installed and diffs key sets and exit codes against the stub.
2. Make the copy structural: a symlink, or a generate step in the build, instead of two files
   plus a `cmp` check. That removes the edit-one-and-forget-the-other failure mode.
3. Add a schema test that asserts the stub's canned output parses as the same shape the Swift
   encoder emits, so a new field fails a test instead of silently missing from the stub.
4. Add a `FAKE_OCR_STATUS` knob so canned output can carry `ocr_status`, `retried` and
   `screenshot_like` without every caller hand-writing a `FAKE_RAW` payload.
5. Keep one authoritative list of the `FAKE_*` knobs, imported or sourced by the tests, so a
   knob that is added or removed is visible in one place.
6. Retire `scripts/check-phase3.sh:11`, or wire it into a workflow, so there is one gate for the
   copy check instead of two with only one of them running.
