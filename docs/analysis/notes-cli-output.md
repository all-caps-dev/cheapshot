# CLI output and CLIIO: what the binary prints and in which shape (CHE-662)

Advisory only. This note adds no source or test change. Sources read in full:
`Sources/CheapshotCLI/Output.swift` (172 lines), `Sources/CheapshotCLI/CLIIO.swift` (119 lines),
`Sources/CheapshotCLI/Runner.swift` (1055 lines), `Sources/CheapshotCLI/RedactCommand.swift`
(682 lines), `Sources/CheapshotCLI/Warm.swift` (23 lines), `Sources/cheapshot/Cheapshot.swift`,
the CLI test files named below, and the MCP consumer `mcp/src/run.ts` and `mcp/src/server.ts`.
Written against a63fa96d; every citation rechecked at e5a2ec19 (no cited file changed between the two).

## Purpose

`Sources/CheapshotCLI/Output.swift` owns the four strings and shapes the binary produces that are
not per-run data: the usage text (`Output.swift:11-122`), the refusal sentence for each
`RefusedReason` (`Output.swift:128-141`), the one redact batch summary line
(`Output.swift:146-152`), and the JSON serializer plus its failure contract
(`Output.swift:154-171`). It prints nothing itself: each function returns a string to a caller
(`Output.swift:10-11`, `Output.swift:128`, `Output.swift:146`, `Output.swift:167`).

`Sources/CheapshotCLI/CLIIO.swift` is the injected I/O boundary every run goes through: stdout and
stderr writers, stdin readers, environment, home, terminal interactivity and clipboard
(`CLIIO.swift:6-39`). Production wiring is `CLIIO.standard` (`CLIIO.swift:88-101`); tests build
their own value (for example `Tests/CheapshotCLITests/RunnerTests.swift:29-39`).

The binary entry point is `Sources/cheapshot/Cheapshot.swift:7-9`: `CLI.run(arguments:)`, with `io`
defaulting to `.standard` (`Runner.swift:7`), then `exit(code)`. `CLI.run` is the only dispatcher (`Runner.swift:7-49`).

The JSON is a cross-language contract, not only a human format. The MCP server runs the binary
with `--json` (`mcp/src/args.ts:108`, `mcp/src/args.ts:138`) and parses stdout as one JSON
document (`mcp/src/run.ts:55`, `mcp/src/server.ts:33`). It also classifies a result as the text
lane by the absence of `error`, `source`, `lines` and `ocr_status` (`mcp/src/run.ts:59-61`), so
those key sets are load-bearing.

## Flow

### Dispatch and early exits

A parse failure prints `cheapshot: <message>\ntry: cheapshot --help\n` to stderr and returns 2
(`Runner.swift:12-13`). `warm` is checked before the parser and takes no options (`Runner.swift:9`,
`Warm.swift:15-19`).

`--help` writes `Output.usage()` to stdout and returns 0 (`Runner.swift:17`). The usage text opens
with `cheapshot <version> - on-device screenshot OCR for AI agents` (`Output.swift:13`), carries
USAGE, OPTIONS, REDACT and EXIT CODES sections (`Output.swift:15`, `Output.swift:50`,
`Output.swift:93`, `Output.swift:112`), and ends with a newline (`Output.swift:120-121`, pinned by
`Tests/CheapshotCLITests/UsageTextTests.swift:70-78`). It documents exit codes 0, 1, 2 and the two
3 cases (`Output.swift:113-119`).

`--version` writes `cheapshotVersion + "\n"` to stdout and returns 0 (`Runner.swift:18`).

Help, version and the ledger run before the redactor is built, so a bad `--rules` file cannot stop
them (`Runner.swift:15-26`); tests pin that (`Tests/CheapshotCLITests/RunnerTests.swift:749-756`).

When a rules file or preset switches a built-in rule off, one stderr line is printed
(`Runner.swift:83-91`, wording in `Sources/CheapshotCLI/Options.swift:398-403`), and the run's JSON
and ledger carry the mark (`Options.swift:390-395`, `Runner.swift:223`, `Runner.swift:247`,
`RedactCommand.swift:191`).

### Read modes: image, PDF, text file, video

Text mode without `--json` writes the redacted text to stdout plus a newline (`Runner.swift:631`),
even when the text is empty (`Tests/CheapshotCLITests/StdinDecodeTests.swift:56-60` expects a bare
`\n`). With more than one file it prints an `== <name>` header before each (`Runner.swift:689`,
`Runner.swift:699`, `Runner.swift:709`). `--stats` adds a stderr line:
`cheapshot: <n> <noun>  <image tokens> image tokens -> <text tokens> text tokens  (saved <n>, <pct>%)`
(`Runner.swift:232-235`, `Runner.swift:735`).

JSON mode emits one envelope built by `payload` with `version`, `results`, `image_tokens` and
`text_tokens`, plus `rules` only when weakened (`Runner.swift:221-225`). The result shapes are:

| Lane | Keys | Source |
|---|---|---|
| image | `file`, `text`, `redactions`, `image_tokens`, `text_tokens`, `lines`, `ocr_status`, `retried`, `screenshot_like`, `thin` | `Runner.swift:742-754` |
| PDF | `file`, `text`, `redactions`, `image_tokens`, `text_tokens`, `pages` (per page `n`, `lane`, `width`, `height`, `lines`), plus `source` with path, sha256 and page count on a file read | `Runner.swift:758-764`, `Runner.swift:686` |
| text file | `file`, `text`, `redactions`, `image_tokens`, `text_tokens` | `Runner.swift:706-707` |
| video | `file`, `text`, `segments`, `frames`, `failed_frames`, `redactions`, `image_tokens`, `text_tokens` | `Runner.swift:1017-1021` |
| error | `file`, `error` | `Runner.swift:654`, `Runner.swift:671`, `Runner.swift:676`, `Runner.swift:994`, `Runner.swift:1002`, `Runner.swift:1007` |

`lines[]` entries are `n`, `text`, `bbox`, `confidence` (`Runner.swift:160-166`). `confidence` is
the number, or JSON null when it is NaN or infinite (`Runner.swift:172-174`). `bbox` is four ints
in pixels with a top-left origin, or `[0, 0, 0, 0]` when any rounded edge is not an Int
(`Runner.swift:184-187`).

Video text mode writes `[stamp]` blocks separated by blank lines (`Runner.swift:1012-1013`,
`Runner.swift:1023`), and its `--stats` line names failed frames when there were any
(`Runner.swift:1031`).

### Ledger and list-rules

`--ledger` text output is built by the ledger type and printed as is (`Runner.swift:321`), or as
by-mode and by-session tables (`Runner.swift:318-319`). JSON is built here with `days`, `runs`,
`inputs`, token counts, `saved`, `redactions`, `percent`, `path`, `raw_runs`, `passthroughs`,
`saved_real`, `saved_alongside` and `percent_real` (`Runner.swift:290-297`); `window_days` appears
only with `--days` (`Runner.swift:298`), `modes` only with `--by-mode` (`Runner.swift:299-305`),
and `sessions` only with `--by-session`, where an untagged group is JSON null, not a label
(`Runner.swift:306-315`). Tests pin the reconciliation between each split and the flat totals
(`Tests/CheapshotCLITests/RunnerTests.swift:908-931`, `RunnerTests.swift:947-971`).

`--ledger --migrate` writes its progress to stdout (`Runner.swift:258-287`) and exits 0 unless the
import throws, which is a stderr line and 1 (`Runner.swift:324`).

`--list-rules` text is a `preset: ...` line, then one padded row per built-in rule and any custom
rules (`Runner.swift:140-151`); JSON is `version`, `preset`, `presets`, `disabled`, `partial`,
`rules` and `custom` (`Runner.swift:126-138`).

### mask, allow, warm

`mask` text mode writes four stdout lines: `masked: <path>`, `boxes: <n> (<n> redacted, <n>
low-confidence)`, `redactions: ...` and the allow notice (`Runner.swift:586-592`). JSON is one
object with `version`, `file`, `masked`, `boxes`, `box_count`, `redactions`, `width`, `height`,
`rounds`, `allowed_seconds` and optional `rules` (`Runner.swift:578-585`). Its failure path emits
`version`, `file`, `error` and returns 1 (`Runner.swift:521-526`).

`allow` prints two stdout lines on success (`Runner.swift:391-393`) or one for a non-image
(`Runner.swift:364`), and it needs a foreground terminal (`Runner.swift:358-361`).

`warm` prints nothing on success and returns 0; any argument is a stderr line and 2; a failed
warm-up is a stderr line and 3 (`Warm.swift:15-22`). The 3 is deliberate so the plugin hook can
tell "knows warm and failed" from "older binary" (`Warm.swift:6-9`).

### clipboard

`--clipboard` text mode prints the redacted text plus a newline (`Runner.swift:976`), or after
`--clipboard-out` writes it back first (`Runner.swift:963-966`), then prints the stderr warning
(`Runner.swift:968`) and the text or the pre-built JSON (`Runner.swift:969-970`). JSON uses the image
or PDF entry shapes with `source` set to `file_url` or `image` (`Runner.swift:857-874`,
`Runner.swift:893-895`), and adds `clipboard_out` with `image` or `text` once a write happened
(`Runner.swift:946`, `Runner.swift:950`). A copied PDF also carries `document` with sha256 and page
count (`Runner.swift:859`). Failures add `error` to the same envelope
(`Runner.swift:799-808`). On `--clipboard-out` the JSON is serialized before the clipboard write
(`Runner.swift:952-959`), the change count is re-checked (`Runner.swift:960-962`), and the run
exits 0 once the write succeeded (`Runner.swift:963-971`).

### redact

Text mode writes one `wrote: <path>` or `would_write: <path>` line per copy to stdout
(`RedactCommand.swift:515`), and every skip, failure, refusal and converted-copy note to stderr
(`RedactCommand.swift:516-521`), followed by the summary from `Output.redactSummary`
(`RedactCommand.swift:198-200`, wording in `Output.swift:146-152`). The summary names skipped
inputs only when there were some (`Output.swift:149`), and a dry run words it as a plan
(`Output.swift:148`, `Output.swift:150`).

JSON mode emits one object with `version`, `command`, `results`, `written`, `skipped`, `failed`,
`refused` and `duplicates`, plus `dry_run` and `would_write` in a dry run and `rules` when weakened
(`RedactCommand.swift:204-210`). Rows carry `file`, `status`, `reason`, then per status:

| Status | Added keys | Source |
|---|---|---|
| written or would_write, image | `output`, `format`, `source_format`, `converted`, `width`, `height`, `frames`, `boxes`, `box_count`, `redactions`, `ocr_status`, `retried`, `screenshot_like`, `rounds`, `metadata_found`, `bytes`, `sha256` | `RedactCommand.swift:634-654` |
| written or would_write, PDF | `output`, `format`, `source_format`, `converted`, `page_count`, `pages_written`, `dpi`, `page_encoding`, `pages`, `box_count`, `bytes`, `sha256` | `RedactCommand.swift:615-631` |
| refused | `error`, plus `retried`, `screenshot_like`, `rounds` and, for a PDF, `page` and `page_count` | `RedactCommand.swift:655-660` |
| skipped or failed | `error`, and `output` when there is one | `RedactCommand.swift:661-663` |

Exit precedence is 3 when anything was refused, else 1 when anything failed, else 0
(`RedactCommand.swift:226-230`). A stdout, stderr or JSON write failure adds one to the failure
count, so a refusal still wins (`RedactCommand.swift:216-221`).

### The serializer

`Output.json` serializes with `.prettyPrinted` and `.sortedKeys`, rejects anything that is not a
valid JSON object, rejects non-UTF-8 output, and appends a trailing newline
(`Output.swift:156-171`). A failure is a run failure, not an empty payload: callers turn the throw
into a stderr line and exit 1 (`Runner.swift:215-218`, `RedactCommand.swift:211-214`), and tests
pin three call sites (`Tests/CheapshotCLITests/RunnerTests.swift:684-706`) and the redact path
(`Tests/CheapshotCLITests/RedactCommandTests.swift:901-912`). The source comment records why: it
used to print `{}` with exit 0, which a caller could read as a run with no results
(`Output.swift:163-166`).

## Edge cases

Non-finite geometry never traps. A NaN, infinite or out-of-Int-range box edge makes the whole box
`[0, 0, 0, 0]` (`Runner.swift:178-187`), and a NaN or infinite confidence is JSON null
(`Runner.swift:168-174`). Tests: `Tests/CheapshotCLITests/LineJSONEdgeTests.swift:26-80`,
`JSONNonFiniteTests.swift:44-64`.

A mask box that clips to nothing is omitted from `boxes` while `box_count` still counts every box
found, so `box_count` can exceed `boxes.count` (`Runner.swift:189-199`, test
`JSONNonFiniteTests.swift:19-38`).

A serialization failure on an error path drops the JSON envelope: `_ = emit(...)` at
`Runner.swift:58`, `Runner.swift:64`, `Runner.swift:523`, `Runner.swift:605`, `Runner.swift:616`,
`Runner.swift:804`, `Runner.swift:994`, `Runner.swift:1002` and `Runner.swift:1007`. `emit` still
prints the serializer error to stderr (`Runner.swift:217`), and these paths already exit 1 (or 3
from the clipboard's `fail`, `Runner.swift:807`), so a `--json` caller gets stderr and a non-zero
exit but no error object.

Only `redact` survives a closed stdout or a gone pipe reader. It ignores SIGPIPE, writes through
`tryOut` and `tryErr`, records the failure, finishes every input and exits 1, or 3 when any input was refused
(`RedactCommand.swift:101-111`, `RedactCommand.swift:216-222`, `RedactCommand.swift:226-230`; tests
`RedactCommandTests.swift:765-784`, `RedactCommandTests.swift:940-968`). Every other mode writes
through `out` and `err` (`Runner.swift:17`, `Runner.swift:631`, `Runner.swift:976`), and on the
standard handles those are `FileHandle.standardOutput.write` and `standardError.write`
(`CLIIO.swift:89-90`), which raise on a closed descriptor (`CLIIO.swift:34-35`); SIGPIPE is ignored
only inside `redact` (`RedactCommand.swift:103-104`), so elsewhere a gone pipe reader ends the
process. `CLIIO.writeOut` and `writeErr` only take the non-raising path when `tryOut` and `tryErr`
are set (`CLIIO.swift:56-66`); in production only `standard` sets them (`CLIIO.swift:99-100`).

Paths printed by `redact` are escaped, and unsafe paths are refused before anything is read
(`RedactCommand.swift:274`, `RedactCommand.swift:299`, `RedactCommand.swift:531-557`). The file,
text and video lanes do not do this: `cheapshot: no such file <path>` (`Runner.swift:655`),
`cheapshot: <path>: <error>` (`Runner.swift:678`) and `== <lastPathComponent>` (`Runner.swift:689`)
print the path raw, and the main parser accepts any positional string (`Options.swift:305-307`,
`Options.swift:372-373`). `--newest` discovers names the parser never saw (`Runner.swift:55`,
`Runner.swift:1039-1048`).

The redact JSON holds no recognized text and no metadata value, only counts, boxes, rule names and
metadata kinds (`RedactCommand.swift:609-611`), and the test asserts the whole key set and scans
the output for canaries (`RedactCommandTests.swift:528-563`).

`readStdin`'s `didSet` clears `readStdinData`, so setting both on a value must set `readStdin`
first (`CLIIO.swift:10-12`, test `StdinDecodeTests.swift:96-101`). `--text -` uses the raw reader
when it exists and falls back to the String reader otherwise (`Runner.swift:600-612`).

`--session ""` is unset and writes no key (`Options.swift:270`, `Runner.swift:249`, test
`RunnerTests.swift:998-1007`). `--via` accepts only the four ledger values
(`Options.swift:271-278`).

`--clipboard` treats blank text as a failed run, not an empty success, and leaves the clipboard
alone (`Runner.swift:917`); a blank screenshot-like image after a retry exits 3
(`Runner.swift:881-885`, `Runner.swift:900-904`). The usage text documents both
(`Output.swift:115-119`).

`--json` output is one pretty-printed multi-line document (`Output.swift:160`), not one object per
line. The MCP consumer uses `JSON.parse` on the whole stdout (`mcp/src/run.ts:55`), so it is
unaffected, but a line-oriented reader would be.

`--ledger --json --migrate` does not emit JSON. The migrate branch prints its progress lines and
returns before the JSON branch is reached (`Runner.swift:258-287`, `Runner.swift:288-289`), and the
parser accepts the combination (`Options.swift:362`).

`--stats` always goes to stderr (`Runner.swift:633`, `Runner.swift:735`, `Runner.swift:912-913`,
`Runner.swift:1026-1031`), and the clipboard write notice goes to stderr on a successful run
(`Runner.swift:968`).

## Test coverage

What is pinned:

| Area | Test | What it proves |
|---|---|---|
| usage text containment and shape | `Tests/CheapshotCLITests/UsageTextTests.swift:11-79` | every listed flag and subcommand appears as a whole token, the banner and EXIT CODES exist, the text ends with a newline |
| reverse drift, parser flags named in usage | `UsageReverseDriftTests.swift:44-51` | every flag string literal in `Options.swift` before the redact MARK is named in the usage text, with the extractor self-test at `UsageReverseDriftTests.swift:55-64` and the `--note-passthrough` exception at `UsageReverseDriftTests.swift:13-15` |
| serializer failure contract | `RunnerTests.swift:684-706` | a failed serialization is a stderr line and exit 1 at the ledger, text and image call sites |
| redact keeps work on a JSON failure | `RedactCommandTests.swift:901-912` | copies and ledger line stay after a forced serialization failure |
| line JSON and redaction | `RunnerTests.swift:465-495`, `RunnerTests.swift:501-513`, `RunnerTests.swift:772-782` | box rounding, per-line redaction, withheld text when a rule eats a newline, join-path rules |
| geometry and confidence edges | `LineJSONEdgeTests.swift:26-80`, `JSONNonFiniteTests.swift:19-64` | zeroed boxes, omitted off-canvas boxes, null confidence |
| envelope and error-entry shapes | `RunnerTests.swift:406-430`, `RunnerTests.swift:840-855`, `RunnerTests.swift:908-971`, `RunnerTests.swift:267-276`, `RunnerTests.swift:711-745` | image, video, ledger, missing-file and directory-failure shapes |
| redact key sets, statuses, exit precedence | `RedactCommandTests.swift:300-345`, `RedactCommandTests.swift:528-563`, `RedactCommandPDFTests.swift:154-173` | exact key sets, status and reason words, exit order, PDF page facts |
| redact stdout and stderr failures | `RedactCommandTests.swift:765-784`, `RedactCommandTests.swift:788-804`, `RedactCommandTests.swift:940-968` | batch continues, ledger written first, descriptor writer never raises |
| mask text and JSON shapes | `MaskTests.swift:122-128`, `MaskTests.swift:180-198`, `MaskTests.swift:573-583` | box counts, `masked:` path, matching failure key sets |
| clipboard output shapes | `ClipboardOutTests.swift:100-137` | `clipboard_out` values and that the raw text never goes back |
| warm | `WarmTests.swift:25-74` | no output on success, exit 2 for arguments, exit 3 on failure |
| stdin and `CLIIO.standard` | `StdinDecodeTests.swift:35-106` | UTF-16 with a mark decodes, bad bytes fail, `readStdin` ordering, raw reader present |
| byte parity with the frozen CLI | `PipelineParityTests.swift:3-9`, `PipelineParityTests.swift:155-161` | stdout, stderr, exit code and ledger are byte-identical to the v0.6.0 CLI for the image, PDF, text and `--newest` lanes |

What is not covered:

- `CLIIO.foregroundTerminal()` (`CLIIO.swift:114-118`) has no direct test; every test injects
  `isInteractive` (`RunnerTests.swift:36`, `MaskTests.swift:26`).
- The `writeOut` and `writeErr` fallback to `out` and `err` (`CLIIO.swift:56-66`) is exercised only
  implicitly; no test asserts its return value on that branch.
- `standardClipboard()`'s non-macOS nil branch (`CLIIO.swift:105-111`) is untested; the portable
  test target does not import `CheapshotCLI`.
- The non-redact modes' behaviour on a closed stdout is untested; only `redact` is
  (`RedactCommandTests.swift:765-784`).
- No test covers a control character in a file-lane path or in a `--newest` discovered name.
- `UsageReverseDriftTests` skips every flag after `// MARK: - cheapshot redact`
  (`Options.swift:406`, test `UsageReverseDriftTests.swift:27-29`), so a new redact flag missing
  from `Output.swift:93-110` is not caught. `UsageTextTests` checks only the flags it lists
  (`UsageTextTests.swift:13-20`).
- No test ties the usage text's numeric defaults (`--min-conf 0.3`, `--scene 0.25`,
  `--max-frames 200`, `--dedupe 0.90` at `Output.swift:54`, `Output.swift:68`, `Output.swift:74`,
  `Output.swift:75`) to the parser's values (`Options.swift:31-32`).
- No exact key-set assertion covers the read envelope or the image, text and video result rows.
  Exact key sets are pinned for redact (`RedactCommandTests.swift:535-553`), PDF pages
  (`RunnerTests.swift:563`) and mask error parity (`MaskTests.swift:579`).

## Follow-ups

1. Widen the closed-pipe guard to every mode. `redact` is protected (`RedactCommand.swift:101-111`)
   and the rest are not (`CLIIO.swift:89-90`), so `cheapshot shot.png | head -1` can raise after the
   OCR work is done. Fix: ignore SIGPIPE for the run as `redact` does (`RedactCommand.swift:103-104`),
   write through `writeOut` and `writeErr`, whose standard writers are the non-raising
   `descriptorWriter` (`CLIIO.swift:71-86`, `CLIIO.swift:99-100`), and have each mode honour the
   returned Bool.
2. Low priority: make the error-path `_ = emit(...)` sites one rule. Nine sites discard the result
   (`Runner.swift:58`, `64`, `523`, `605`, `616`, `804`, `994`, `1002`, `1007`); the error still
   reaches stderr (`Runner.swift:217`) and the exit is already non-zero, so the only loss is the
   JSON error object. A shared helper would make that explicit.
3. Escape paths in the file lane the way `redact` does. `RedactCommand.printable`
   (`RedactCommand.swift:547-557`) already exists; applying it at `Runner.swift:655`,
   `Runner.swift:678` and `Runner.swift:689` would stop a `--newest` name with a newline from
   forging a line. The parser's control-character check covers only `redact` and `mask --out`
   (`Options.swift:147`, `Options.swift:634`).
4. Interpolate the usage text's numeric defaults from the parser, as `--quality` already does
   (`Output.swift:100`, `Options.swift:464`). The literals at `Output.swift:54`, `68`, `74` and `75`
   duplicate `Options.swift:31-32`, and no test compares them.
5. Extend `UsageReverseDriftTests` past the redact MARK. The redact flags are documented in
   `Output.swift:93-110` but excluded from the reverse check
   (`UsageReverseDriftTests.swift:27-29`), so the section most likely to drift is the one not
   checked.
6. Document the single-document JSON contract. `Output.json` is pretty-printed
   (`Output.swift:160`) and the MCP relies on parsing the whole stdout (`mcp/src/run.ts:55`). The
   usage text says only `--json emit JSON` (`Output.swift:52`); one sentence that a run writes
   exactly one JSON document, while text mode writes lines, would keep a future consumer from
   assuming NDJSON. Say there too that `--migrate` ignores `--json` and prints lines
   (`Runner.swift:258-287`).
7. Pin the usage text's exit-code section to the code. `Output.swift:113-119` states 0, 1, 2 and
   two 3 cases; `Runner.swift:12`, `Runner.swift:737`, `RedactCommand.swift:226-230`,
   `Runner.swift:917` and `Warm.swift:21` are where they come from. No test compares the two
   beyond `UsageTextTests` checking that `EXIT CODES` exists (`UsageTextTests.swift:76`).
