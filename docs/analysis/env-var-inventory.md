# Environment variable inventory

Read-only inventory of every environment variable read by the Swift sources, shell
scripts, plugin hooks and MCP server, built on origin/main 6f0ac742 and checked by the review
against the current tree origin/main e5a2ec19. The sweep covered
`Sources/`, `scripts/`, `plugin/` and `mcp/src/` for `getenv`, `ProcessInfo`
environment access, `$VAR` and `process.env`, and each hit was read in context.
Test fixtures under `plugin/tests/`, `Tests/` and `mcp/test/` were read where they
are the only reader of a variable, and are marked as test-only.

No source file was changed for this inventory.

## Summary

Sixty distinct variables are read. Twenty-seven affect shipped behaviour, the build,
CI or the test suite; the other thirty-three are test-fixture knobs that never run in
production.

- **Redaction safety switches are opt-in. The Read hook, the MCP server and `mask` always run every built-in rule; an agent's own Bash runs do so only when it passes `--all-rules`.**
  `CHEAPSHOT_STRICT` and `CHEAPSHOT_NO_WARM` only make the hook stricter or cheaper.
  `CHEAPSHOT_PASSTHROUGH=1` and `CHEAPSHOT_ALLOW_RAW=1` are the two deliberate
  bypasses; both require a person to set them. `CHEAPSHOT_RULES` can add rules, and a version 2
  file's `preset` and `disabled` list can switch built-in rules off for a person's own CLI runs
  (`cheapshot <file>`, `redact`, `--clipboard`, `--clipboard-out`; `Sources/CheapshotCLI/Runner.swift:97`).
  The Read hook, the MCP server and `mask` ignore those switches (`--all-rules`). A named file
  that is broken makes the hook deny, never pass pixels.
  `CHEAPSHOT_READ_BUDGET` (added in #231) can only raise the CLI read budget, up to
  100 s, and both hooks unset it before they run the binary.
- **Location knobs:** `CHEAPSHOT_HOME`, `TMPDIR`, `PATH`, `CHEAPSHOT_BIN`,
  `LOCALAPPDATA` and `HOME` decide where the ledger, rules, temp files, masked
  copies and binary live. `CHEAPSHOT_BIN` is the only one that can point the MCP
  server at a binary other than `cheapshot` on PATH.
- **The README documents only seven of the fifty-nine:** `CHEAPSHOT_HOME`,
  `CHEAPSHOT_RULES`, `CHEAPSHOT_STRICT`, `CHEAPSHOT_PASSTHROUGH`,
  `CHEAPSHOT_NO_WARM`, `PATH` and `PREFIX`. The rest are undocumented there,
  including the safety-relevant `CHEAPSHOT_ALLOW_RAW` and the new
  `CHEAPSHOT_READ_BUDGET`. The README names `$CHEAPSHOT_RULES` (`README.md:16`) but
  not that a broken named file makes the hook deny.
- **Exact-value gates:** `CHEAPSHOT_ALLOW_RAW`, `CHEAPSHOT_STRICT`,
  `CHEAPSHOT_PASSTHROUGH` and `CHEAPSHOT_NO_WARM` compare against the literal
  string `1`. `CHEAPSHOT_BREW_STYLE_OPTIONAL` compares against `true`. Any other
  value is treated as unset.
- **Windows is a separate read path:** `LOCALAPPDATA` is the only Windows-specific
  variable, used by the portable ledger location rule.

## Variables

Table legend: "Where read" gives `file:line` for the read. "Default" is what the
code does when the variable is unset or empty. A path in the Where column without
a directory is under `plugin/hooks/` or `scripts/` as named.

### Sources and CLI

| Variable | Where read | What it changes | Default |
|---|---|---|---|
| `CHEAPSHOT_RULES` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:30`; checked as set at `plugin/hooks/cheapshot-read.sh:737` | Names a custom rules JSON file ahead of the default `rules.json`. A version 2 file can add rules and, through `preset` and `disabled` (`Sources/CheapshotPortable/Redaction/RuleFile.swift:7`), switch built-in rules off for a person's own CLI runs; the Read hook, the MCP server and `mask` ignore those switches (`--all-rules`, `Sources/CheapshotCLI/Runner.swift:102-106`), but a bare `cheapshot <file>` run from Bash, an agent's included, honours them unless it passes `--all-rules` (`plugin/skills/cheapshot/SKILL.md:46` asks agents to). A named file is strict: missing or broken is an error, not a warning. The Read hook treats a set value as fail-closed when it cannot capture the binary's stderr. | Unset: `rules.json` beside the ledger if it exists (`Pipeline.swift:31-33`), else built-in rules only. |
| `CHEAPSHOT_HOME` | `Sources/CheapshotPortable/Ledger/Ledger.swift:181`, `:212` | Directory that holds `ledger.jsonl`; also where the fallback `rules.json` is looked for. | Unset: `~/Library/Application Support/cheapshot` on macOS; `%LOCALAPPDATA%\cheapshot` on Windows; an error when macOS has no home or Windows has neither variable. |
| `TMPDIR` | `Sources/CheapshotCLI/Runner.swift:336`, `:510`; `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:72`; `plugin/hooks/cheapshot-read.sh:389`; `plugin/hooks/cheapshot-warm.sh:61`; `mcp/src/run.ts:134`, `:141`; `scripts/check-mask.sh:49` (sets it for its own runs); `scripts/docling-save:65`; every `scripts/*.sh` that calls `mktemp` | Base for the one-shot allow file, masked and stripped copies, ffmpeg frames, the hook's temp copies and warm-up stamp, and each MCP run's private folder. The MCP server overrides it per run. | Unset or empty: `/tmp` in the CLI and hooks; `NSTemporaryDirectory()` for video; `os.tmpdir()` in the MCP server. |
| `PATH` | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:84`; `plugin/hooks/cheapshot-read.sh:234`, `:618`, `:772`; `plugin/hooks/cheapshot-warm.sh:56`; `plugin/scripts/cheapshot-statusline.sh:29-30`; `scripts/docling-save:30`, `:82`; `scripts/check-mask.sh:55` | Finds `ffmpeg`, the `cheapshot` binary, `jq` and `docling`; the hook and MCP server invoke `cheapshot` by name. | Unset: `ffmpeg` falls back to `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin` and `/usr/bin`; `cheapshot` must otherwise be on PATH or set through `CHEAPSHOT_BIN`. |
| `LOCALAPPDATA` | `Sources/CheapshotPortable/Ledger/Ledger.swift:224` | Windows-only: base directory for `cheapshot\ledger.jsonl` when `CHEAPSHOT_HOME` is unset. | Unset: error on Windows when `CHEAPSHOT_HOME` is also unset. |
| `HOME` | `scripts/docling-save:31`; the Swift sources do not read `$HOME` directly but call Foundation's `NSHomeDirectory()` at `Sources/CheapshotCLI/CLIIO.swift:93`, `Sources/CheapshotPortable/Ledger/Ledger.swift:179`, `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:5`, `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:88`, `Sources/CheapshotCLI/Runner.swift:1053` | User home used for the ledger default, the migration TSV folder, the Docling venv fallback, the ffmpeg install fallback and the `~/Desktop` fallback. | The user's home directory. |
| `CHEAPSHOT_READ_BUDGET` | `Sources/CheapshotCore/OCR/OCR.swift:60`, `:64-68`; used by `Sources/CheapshotCore/OCR/VisionGate.swift:108`; unset by `plugin/hooks/cheapshot-read.sh:63` and `plugin/hooks/cheapshot-warm.sh:44` | Seconds a user read may take. It can only raise the budget, from `readBudget` up to 100 s, and a raised budget also raises the per-request Vision deadline. Explicit totals (warm-up, tests) ignore it. Pinned by `Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift`, `plugin/tests/test-hook.sh:2121-2127` and `plugin/tests/test-warm.sh:269-277`. | Unset, not a finite number, under `readBudget` or over 100: `readBudget` (25 s, `OCR.swift:48`). |

### MCP server (`mcp/src`)

| Variable | Where read | What it changes | Default |
|---|---|---|---|
| `CHEAPSHOT_ALLOW_RAW` | `mcp/src/args.ts:28`, `:32`, `:39`, `:105`, `:136` | When exactly `1`, lets a tool call pass `raw: true` and skip redaction. The model cannot change it mid-session; it comes from the shell or MCP config that starts the server. | Unset or any value other than `1`: `raw: true` is refused. |
| `CHEAPSHOT_BIN` | `mcp/src/run.ts:122`, `:180` | Absolute path to the cheapshot binary the MCP server runs, instead of resolving `cheapshot` on PATH. | Unset: `cheapshot` on PATH. |

### Plugin hooks (`plugin/`)

| Variable | Where read | What it changes | Default |
|---|---|---|---|
| `CHEAPSHOT_STRICT` | `plugin/hooks/cheapshot-read.sh:95` | `1` makes the Read hook fail closed on every failure (deny) instead of passing a PDF through or asking the user. | `0` (unset). |
| `CHEAPSHOT_PASSTHROUGH` | `plugin/hooks/cheapshot-read.sh:241`, `:261`, `:752`; `plugin/hooks/cheapshot-warm.sh:47` | `1` makes the Read hook step aside so pixels go through unredacted, and turns the warm-up off. | `0` (unset). |
| `CHEAPSHOT_NO_WARM` | `plugin/hooks/cheapshot-warm.sh:46` | `1` turns off the Vision warm-up hook. | `0` (unset). |
| `CHEAPSHOT_NO_ORIGINALS` | `plugin/hooks/cheapshot-pixels.sh`, `plugin/hooks/cheapshot-read.sh` | `1` turns off `#originals` (CHE-903) and keeps `#pixels`; `CHEAPSHOT_NO_PIXELS=1` and `CHEAPSHOT_STRICT=1` turn it off too. | `0` (unset). |
| `CHEAPSHOT_TEST_HOOK_BUDGET` | `plugin/hooks/cheapshot-read.sh:70-73` | Test-only override that can only shrink the hook budget: a whole number 1 to 29 for images, 1 to 99 for PDFs. Anything else is ignored. | Unset: 30 s image budget, 100 s PDF budget. |
| `CLAUDE_PLUGIN_ROOT` | `plugin/hooks/hooks.json:9`, `:20`, `:31`; checked at `scripts/check-plugin.sh:30` | Resolves the hook script path in the PreToolUse, SessionStart and UserPromptSubmit commands. Expanded by Claude Code, not by the script. | Set by Claude Code when the plugin runs. |
| `PWD` | `plugin/hooks/cheapshot-read.sh:203`, `:273` | Fallback base for resolving a relative Read path when the hook JSON has no `.cwd`. | The hook process's working directory. |
| `BASH_VERSION` | `plugin/hooks/cheapshot-read.sh:488`, `:491` | When set (the script runs under bash), enables job control so the watchdog can signal the whole process group. | Unset under dash or plain POSIX sh; the hook then signals the process tree from `ps`. |

### Build, CI and helper scripts (`scripts/`)

| Variable | Where read | What it changes | Default |
|---|---|---|---|
| `CHEAPSHOT_BREW_STYLE_OPTIONAL` | `scripts/check-formula.sh:29`; set in `.github/workflows/ci.yml:74` | `true` lets a self-hosted runner skip `brew style` when Homebrew's vendor folder is not writable. | Unset: `brew style` always runs. |
| `GITHUB_ACTIONS` | `scripts/check-formula.sh:31` | When set, a skipped `brew style` prints a GitHub `::warning` annotation. | Unset: no annotation. |
| `CI` | `scripts/check-ios-core.sh:88`; `scripts/check-mcp.sh:7`; `scripts/check-site.sh:8` | `true` makes `check-ios-core` fail when no iOS 17+ Simulator is present; any non-empty value makes the npm checks run `npm ci`. | Unset: local behaviour (skip with a note; `npm ci` only when `node_modules` is missing). |
| `MIN_TESTS` | `scripts/check-ios-core.sh:64` | Minimum executed test count for the iOS run. | `1166`. |
| `DERIVED_DATA` | `scripts/check-ios-core.sh:56` | `xcodebuild` derived-data path. | `.build/xcode-ios`. |
| `DOCLING` | `scripts/docling-save:29` | Docling binary path. | Unset: `docling` on PATH, then `~/.local/share/docling-venv/bin/docling`. |
| `DOCLING_PYTHON` | `scripts/docling-save:38` | Python used for the manifest step. | Unset: the `python` beside Docling, then `python3`. |
| `NEEDS` | `scripts/ci-test-gate.sh:8`; set in `.github/workflows/ci.yml:178` from `toJSON(needs)` | JSON object the aggregate `test` job checks to decide whether every required macOS job passed or skipped on a docs-only PR. | Unset or empty: the gate fails. |
| `PREFIX` | `Makefile:2` | Install prefix for `make install`. A make variable, not read by any shell script. | `/usr/local`. |

### Test-suite switch

| Variable | Where read | What it changes | Default |
|---|---|---|---|
| `CHEAPSHOT_LARGE_FUZZ` | `Tests/CheapshotCoreTests/JPEGExitTests.swift:614`; `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:546`, `:1282`, `:1567`; `Tests/CheapshotCoreTests/MaskFenceLayoutTests.swift:299`; `Tests/CheapshotPortableTests/BandsDifferentialTests.swift:22`; `Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:38`; `Tests/CheapshotPortableTests/JPEGScanVerifierTests.swift:559`; `Tests/CheapshotPortableTests/LayoutMainOracleTests.swift:193`; `Tests/CheapshotPortableTests/MarkupDecodeDifferentialTests.swift:15`; `Tests/CheapshotPortableTests/ReadCoverageDifferentialTests.swift:17` | `1` raises fuzz mutation counts and page counts in the slow and differential suites (for example 20,000 to 200,000 mutations, 3,000 to 20,000 pages). | Unset: the small counts. |

### Test fixture knobs

These are read only by test harnesses. They never affect a shipped run.

| Variable | Where read | What it changes | Default |
|---|---|---|---|
| `ARGS` | `scripts/test-check-ios-core.sh:90` | Extra flags passed to `check-ios-core.sh` for one test case. | Unset: no extra flags. |
| `FAKE_DIR` | `scripts/test-check-ios-core.sh:17-31` | Fixture folder for the fake `simctl`, `xcodebuild` and `grep`. | Unset: the harness must set it. |
| `FAKE_GREP_RC` | `scripts/test-check-ios-core.sh:40` | Exit code the fake `grep` returns for the AppKit guard. | Unset: normal grep behaviour. |
| `STUB_UNAME` | `scripts/check-workflows.sh:329` | Value the stub `uname` prints, so the workflow check can simulate macOS and Windows. | Unset: empty output. |
| `STUB_LOG` | `scripts/test-check-test-floors.sh:17` | File the stub `swift` prints. | Unset: the stub's `cat` fails; tests always set it. |
| `STUB_EXIT` | `scripts/test-check-test-floors.sh:17` | Exit code of the stub `swift`. | `0`. |
| `FAKE_LOG` | `plugin/tests/fake-bin/cheapshot:29` | Appends each argv line to this file. | Unset: no log. |
| `FAKE_ENV_LOG` | `plugin/tests/fake-bin/cheapshot:30` | Appends one line per call: the value of `CHEAPSHOT_READ_BUDGET`, or `unset`, so a test can prove the hooks never pass it on. | Unset: no log. |
| `FAKE_VERSION` | `plugin/tests/fake-bin/cheapshot:31` | Version reported by `--version` and the JSON `version` field. | `0.6.1`. |
| `FAKE_OLD` | `plugin/tests/fake-bin/cheapshot:33` | `1` rejects `--all-rules` like a pre-0.6.5 binary. | Unset. |
| `FAKE_NOTEXT` | `plugin/tests/fake-bin/cheapshot:38` | `1` rejects `--no-text-files` like a pre-text-lane binary. | Unset. |
| `FAKE_NOSESSION` | `plugin/tests/fake-bin/cheapshot:43` | `1` rejects `--session` like a pre-tag binary. | Unset. |
| `FAKE_NOVIA` | `plugin/tests/fake-bin/cheapshot:48` | `1` rejects `--via` like a pre-CHE-95 binary. | Unset. |
| `FAKE_TEXT_EXIT` | `plugin/tests/fake-bin/cheapshot:55` | Exit code for a `--text` run instead of printing the file. | `0`. |
| `FAKE_TERM_EXIT0` | `plugin/tests/fake-bin/cheapshot:63` | `1` makes SIGTERM end the run with exit 0 and no output. | Unset. |
| `FAKE_TERM_IGNORE` | `plugin/tests/fake-bin/cheapshot:66` | `1` makes the run ignore SIGTERM. | Unset. |
| `FAKE_SLEEP` | `plugin/tests/fake-bin/cheapshot:67` | Seconds every read waits in a child `sleep`, like a slow Vision pass. | Unset: no sleep. |
| `FAKE_PIDS` | `plugin/tests/fake-bin/cheapshot:69` | File that receives the process pid and the sleep pid, plus a `done` line if the sleep finishes. | Unset. |
| `FAKE_EXIT` | `plugin/tests/fake-bin/cheapshot:74` | Exit code of the fake run. | `0`. |
| `FAKE_STDERR` | `plugin/tests/fake-bin/cheapshot:77` | Stderr line on failure; set but empty prints none. | Unset: a default fake failure line. |
| `FAKE_RAW` | `plugin/tests/fake-bin/cheapshot:80` | Prints this text verbatim on stdout and exits 0, for malformed-output tests. | Unset: normal JSON output. |
| `FAKE_RAW_STDERR` | `plugin/tests/fake-bin/cheapshot:81` | Extra stderr line on a `FAKE_RAW` run. | Unset. |
| `FAKE_EMPTY_TEXT` | `plugin/tests/fake-bin/cheapshot:84` | `1` makes every result have empty text. | Unset. |
| `FAKE_PARTIAL` | `plugin/tests/fake-bin/cheapshot:90` | `1` prints one good result plus one error entry and exits 1. | Unset. |
| `FAKE_PAGES` | `plugin/tests/fake-bin/cheapshot:102` | PDF page count for a `--newest` run. | `5`. |
| `FAKE_SPLIT` | `plugin/tests/fake-bin/cheapshot:113` | `1` or `2` adds the split ledger fields (`saved_real`, `saved_alongside`, `percent_real`) like a CHE-94 binary. | Unset. |
| `CHEAPSHOT_MEASURE_OUT` | `Tests/CheapshotCoreTests/PDFRedactMeasurementTests.swift:166`; `Tests/CheapshotCoreTests/MaskFenceCostMeasurementTests.swift:81`; `Tests/CheapshotCoreTests/LoaderDiffMeasurementTests.swift:232`; `Tests/CheapshotPortableTests/TokenRuleScalingMeasurementTests.swift:66` | Path of the markdown report a measurement test writes; set, the gated measurement test runs. | Unset: the measurement tests skip. |
| `CHEAPSHOT_MEASURE_COMMIT` | `Tests/CheapshotPortableTests/TokenRuleScalingMeasurementTests.swift:144` | Commit recorded in the token-rule scaling report. | Unset: the report says "not recorded". |
| `CHEAPSHOT_MEASURE` | `Tests/CheapshotCoreTests/OCRBandingMeasurementTests.swift:46` | `1` runs the OCR banding measurement. | Unset: the test skips. |
| `CHEAPSHOT_TIMING` | `Tests/CheapshotCoreTests/MaskTimingTests.swift:10` | `1` runs the mask timing test (meant for a release build, `MaskTimingTests.swift:2`). | Unset: the test skips. |
| `CHEAPSHOT_WRITE_FIXTURES` | `Tests/CheapshotPortableTests/FlatPDFWriterTests.swift:262` | `1` writes the golden two-page PDF into the source tree and fails, so the new bytes get reviewed. | Unset: the test compares bytes. |
| `HOOK_SH` | `plugin/tests/test-hook.sh:28-30`, `:425`; `plugin/tests/test-warm.sh:3`, `:30`, `:167` | Shell that runs the hook under test, for example `HOOK_SH=dash`. | Unset: `sh`. |
| `WARM_EXIT` | `plugin/tests/test-warm.sh:192` (the "new" stub binary the suite writes), set at `:233` | Exit code of the stub's `warm` run. | `0`. |

`BIN` (`plugin/tests/test-warm.sh:26-30`) and `OCR_VER` (`plugin/tests/test-hook.sh:771-775`) are shell variables that each suite sets inline for one call, not knobs read from the caller's environment, so they are not counted. `WARM_EXIT` is also set for one call (`plugin/tests/test-warm.sh:233`) but is counted, because it crosses a process boundary: the stub binary reads it from its environment, while `BIN` and `OCR_VER` stay inside the test shell.

## Variables the README does not mention

The README names `CHEAPSHOT_HOME`, `CHEAPSHOT_RULES`, `CHEAPSHOT_STRICT`,
`CHEAPSHOT_PASSTHROUGH`, `CHEAPSHOT_NO_WARM`, `PATH` and `PREFIX`. It does not
mention the following.

**Shipped behaviour, safety or paths:**

- `CHEAPSHOT_ALLOW_RAW`: the only way an MCP caller may skip redaction.
- `CHEAPSHOT_READ_BUDGET`: raises the CLI read budget up to 100 s; the hooks unset
  it.
- `CHEAPSHOT_BIN`: points the MCP server at a non-PATH binary.
- `TMPDIR`: decides where allow entries, masked copies, video frames and hook temp
  files go.
- `LOCALAPPDATA`: the Windows ledger base.
- `HOME`: the home directory behind the default ledger and Desktop paths (the
  README writes `~` rather than the variable).

**Plugin hooks:**

- `CHEAPSHOT_TEST_HOOK_BUDGET`: test-only, but it is the documented way the hook's
  budget is pinned.
- `CLAUDE_PLUGIN_ROOT`: required for the hook commands to resolve.
- `PWD` and `BASH_VERSION`: shell-provided, not user knobs.

**Build, CI and helper scripts:**

- `CHEAPSHOT_BREW_STYLE_OPTIONAL`, `GITHUB_ACTIONS`, `CI`, `MIN_TESTS`,
  `DERIVED_DATA`, `NEEDS`.
- `DOCLING` and `DOCLING_PYTHON`: the README links the Docling page but does not
  name these two variables.
- `CHEAPSHOT_LARGE_FUZZ`: the slow-suite switch, mentioned only in test comments
  and CI comments.

**Test fixtures:** `ARGS`, `FAKE_DIR`, `FAKE_GREP_RC`, `STUB_UNAME`, `STUB_LOG`,
`STUB_EXIT`, `CHEAPSHOT_MEASURE_OUT`, `CHEAPSHOT_MEASURE_COMMIT`, `CHEAPSHOT_MEASURE`,
`CHEAPSHOT_TIMING`, `CHEAPSHOT_WRITE_FIXTURES`, `HOOK_SH`, `WARM_EXIT` and every `FAKE_*` knob, including `FAKE_ENV_LOG`, in the fake binary. These are documented in
`plugin/tests/fake-bin/cheapshot:6-28` and in the test scripts and test comments, not in the README.

## Follow-ups

1. **Say in the README what a broken `CHEAPSHOT_RULES` file does.** The README
   already names the environment form (`README.md:16`) but does not say that a named
   file that is broken makes the hook deny rather than pass pixels
   (`cheapshot-read.sh:676-678`, `:737-744`).
2. **Document the MCP environment in the README's MCP section.**
   `CHEAPSHOT_ALLOW_RAW` and `CHEAPSHOT_BIN` are read by the server
   (`mcp/src/args.ts:28`, `mcp/src/run.ts:122`) and are currently discoverable only
   from the tool descriptions and source.
3. **Add one table of hook switches to the README or site docs.** It should list
   `CHEAPSHOT_STRICT`, `CHEAPSHOT_PASSTHROUGH`, `CHEAPSHOT_NO_WARM` and the
   test-only `CHEAPSHOT_TEST_HOOK_BUDGET`, with the exact `1` gate for each.
4. **Note the PATH dependency in the install section.** The hook runs `cheapshot`
   and `jq` by name (`cheapshot-read.sh:234`, `:618`, `:772`), so a PATH that puts
   another `cheapshot` first changes what the hook runs. `CHEAPSHOT_BIN` does not
   affect the hook; it is MCP-only.
5. **Add a short contributor note for build and test variables.** `CI`,
   `MIN_TESTS`, `DERIVED_DATA`, `CHEAPSHOT_BREW_STYLE_OPTIONAL`,
   `CHEAPSHOT_LARGE_FUZZ`, `DOCLING`, `DOCLING_PYTHON` and `NEEDS` are all
   meaningful to a contributor and are currently spread across script comments.
6. **Keep the test-fixture knobs in one place.** The fake binary's comment
   (`plugin/tests/fake-bin/cheapshot:6-28`) already lists most of them; the
   `FAKE_DIR`, `FAKE_GREP_RC`, `ARGS`, `STUB_*`, `HOOK_SH` and `WARM_EXIT` knobs live only in the test
   scripts, and the Swift test switches only in their test files. A `docs/analysis` or `CONTRIBUTING` pointer would make them findable.
7. **`PREFIX` is a Makefile variable, not an app environment variable.** The
   README's `PREFIX=...` line works because make reads it from the environment or
   the command line (`Makefile:2`); no Swift or shell code reads it.
