---
title: Ledger
description: Where the ledger lives, the shape of one line, and how to total, export, or migrate it.
---

Every image, PDF, video and `cheapshot redact` run appends one JSON line to a
ledger file, so the savings add up across every screenshot, PDF and recording
you ever read. A `--text` run adds one only with
[`--cost-of`](#text-with-a-known-source---cost-of), and a `cheapshot mask` you
run in a terminal adds none.

## Where it lives

If `$CHEAPSHOT_HOME` is set and not empty, the file is
`$CHEAPSHOT_HOME/ledger.jsonl`. Otherwise it is
`~/Library/Application Support/cheapshot/ledger.jsonl`.

## One line

```json
{"image_tokens":1550,"inputs":1,"mode":"image","redactions":10,"saved":1496,"text_tokens":54,"ts":"2026-09-08T01:05:35Z"}
```

`mode` is `image`, `pdf`, or `video` for a run, `redact` for a `cheapshot redact`
run (zero tokens, `inputs` is the number of copies written), and `passthrough`
(below). A run that mixes PDFs
and screenshots writes one line per kind. They are kept apart because the PDF
number is an estimate of what sending the pages as a PDF would have cost (each
page's image plus its extracted text, both counted in `image_tokens`), not a
measured saving, and mixing the two would quietly inflate the total.

`redactions` is the number of hits for the run, across every rule. A new
built-in rule (see [Redaction](/cheapshot/redaction/)) can raise it for the
same screenshot.

A run with redaction off (`--raw`) adds `"raw":true`. A redacted run has no
`raw` key, so old and new redacted lines look the same.

A run with any built-in rule switched off by the
[rules file or `--preset`](/cheapshot/redaction/#rules-file-version-2) adds
`rules_off`, the number of built-in rules that were off. A run with every
built-in rule on has no `rules_off` key.

A run whose default `rules.json` had an unknown top-level key, such as a
misspelt `rules` that drops every custom rule, adds `rules_ignored_keys`, the
number of keys that were ignored. It is a count, never the key names, and
`--json` carries the same count as `ignored_keys` in its `rules` key. A run
with no ignored key has no `rules_ignored_keys` key. A `masked` line (below)
carries it too when the copy it stands for was masked while the default
`rules.json` had an ignored key.

The Claude Code hook also writes a zero-token line each time it lets
the pixels through, with `mode` set to `passthrough` and a reason, never a path:

```json
{"image_tokens":0,"inputs":1,"mode":"passthrough","passthrough_reason":"allow","redactions":0,"saved":0,"text_tokens":0,"ts":"2026-11-20T00:00:00Z"}
```

`passthrough_reason` is one of `allow`, `passthrough_env`, `error`, `over_cap`,
`no_text`, `masked` or `originals`. Only older hooks wrote `over_cap` for a PDF over the page
limit. The current hook writes `error` only when an image is missing and it lets
Read report the missing file. `masked` means the model was shown a masked copy of an
image (`#pixels`): the pixels it saw are that copy's, with risky text painted
over, not the original's. `originals` means the model was shown an unredacted
copy a person approved with `#originals` and its code, one line per image shown. These lines stay out of the savings and the
`--by-mode` and `--by-session` splits.
`--ledger` counts them as `passthroughs`, counts raw runs as `raw runs`, and
prints both when either is not zero; `--json` always carries `raw_runs` and
`passthroughs`.

The masked lines are also counted on their own. `--ledger` adds a
`masked images` row when there is at least one, and `--json` always
carries `masked_images` (0 when there is none). They are counted inside
`passthroughs` too, and add nothing to `saved`, `saved_real`,
`saved_alongside`, either percent, `runs` or the token totals: a masked view
sends pixels, so it saves nothing.

```
  raw runs       0
  passthroughs   3
  masked images  2  (pixels sent, not in saved)
```

The `masked` line is written by `cheapshot mask --redeem`, when the hook uses up a
ticket. The hook writes every other pass-through line with `--note-passthrough`,
which is plumbing for hooks and not in `--help`:

```bash
cheapshot --note-passthrough <reason> [--via <how>] [--session <id>]
```

The reason comes first; any other reason is a usage error (exit 2), and so is
anything after it except `--via` and `--session` (an unknown flag says
`unknown option`). The reason and `--via` come from fixed lists, so neither can
carry a path. `--via` takes the same values as on a run (see
[below](#how-the-run-was-asked-for---via)). `--session` is the same opaque id
as on a run (see [by session](#splitting-the-total-by-session-and-by-model)):
free text the caller is trusted to supply, so never pass a path there. Each
adds its key to the line, as on a run. Both are optional, so a hook that calls
`cheapshot --note-passthrough allow` as before writes the same line as before.
A binary from before `masked` refuses it with the five-reason message, and one
from before the flags refuses `--via` and `--session` after the reason; both
exit 2 and write nothing.
The Claude Code plugin's Read hook passes `--session` with its session id on
every pass-through line, and sends the note again with the reason alone when the
binary refuses the flag (exit 2).

## Text with a known source (`--cost-of`)

`cheapshot --text` redacts text that is already text, so it writes no ledger line. When that
text came out of an image or a PDF some faster way (`pdftotext`, say), `--cost-of <file>` names
the file, and the run writes one line for it:

```bash
pdftotext report.pdf - | cheapshot --text - --cost-of report.pdf --via auto_ocr
```

- **PDF** (`mode` `pdf`, `inputs` 1): `image_tokens` is the sum over every page of what that page
  costs to send: its image, at most 1,568 tokens on every model, plus the text in the PDF's own
  text layer (see [Output](/cheapshot/use/#output)). `--pages N|N-M` prices only those pages. No
  page is rendered or OCR'd, so a 15-page paper is priced in under half a second.
- **Image** (`mode` `image`, `inputs` 1): `image_tokens` is what the image costs at its upright
  pixel size, read from the file's metadata.
- `text_tokens` is the estimate every run uses, about four characters per token, of the exact
  redacted text the run printed; `redactions` is that text's hit count. Both are counted on
  this machine; nothing leaves it.

The cost file's type comes from its name, as for a file read: a `.pdf` is a PDF, an image type
is an image, a text name (a `.md`) is refused, and any other name (no type, a `.docx`) is
offered to the image decoder, as a file read offers it, and refused when the decoder finds no
image size. `--stats` adds the savings line a file read prints
(`cheapshot: 1 pdf(s)  32311 image tokens -> 9957 text tokens  (saved 22354, 69%)`) after the
usual `--text` line, from the same numbers; `--json` puts the cost in `image_tokens`.
`--no-ledger`, `--via`, `--session`, `--raw` and a rules file that switches rules off mark the
line as they do any other.

Empty text (a `pdftotext` that failed, a scanned PDF that gave only form feeds) is not a saving:
the text is printed, no ledger line is written, no saving is shown (`--stats` prints no
savings line, `--json` gives `image_tokens` 0), and the run warns and exits 3 as below; with
`--no-ledger` an empty run only reports the cost (`--stats`, `--json`) and exits 0.

A cost file that is missing, not a regular file, not an image or PDF, or that a PDF read would
refuse (locked, a `--pages` range outside it, a page with an invalid media box) never holds back
the text: the redacted text is still printed, no ledger line is written, stderr carries one
`cheapshot: warning: --cost-of <file>: ...` line, `--json` adds `cost_error`, and the run exits 3.
Exit 1 still means no redacted text was printed (stdin or the text file could not be read), so a
hook can branch on the code alone.
`--cost-of` without `--text`, or with `--ledger`, is a usage error (exit 2), as is `--pages`
with a cost file that is not a PDF.

## Reading it

```bash
cheapshot --ledger          # cumulative savings across every run
cheapshot --ledger --json   # the same totals as JSON
cheapshot --no-ledger shot.png   # read this one without recording it
```

`cheapshot --ledger --json --days 7` limits the totals to the last seven days and adds
`"window_days": 7` to the JSON. The Claude Code [status line segment](/cheapshot/claude-code/#status-line)
uses exactly that call.

## Splitting the total by mode

One number for the whole ledger hides which kind of input earned it, and the kinds
are not comparable. `--by-mode` splits the same window, biggest saving first:

```bash
cheapshot --ledger --by-mode
```

```
cheapshot ledger  (10 days, by mode)
  mode        runs    inputs   image tokens   text tokens          saved     %  redactions
  video        939     68275      125892675       8203393      117689282    93        2923
  image       1082      1096        1769456        249533        1541275    87         323
  pdf           18        18          96626         42203          54423    56           3
  TOTAL       2039     69389      127758757       8495129      119284980    93        3249
```

Read that table before quoting the total as money saved. A screenshot row is close
to real avoided spend, because you would have pasted that image into a model. A
video row usually is not: the 68,275 frames above were never going to be uploaded
one by one at any price, so that saving is a capability you gained, not a bill you
dodged. The two live in one file and should not be added together in a sentence
about cost.

`--by-mode` combines with `--json` and `--days`. In JSON it adds a `modes` array
alongside the flat totals, one object per mode with the same keys plus `mode`. The
key is absent without the flag, so an existing parser sees no change. The rows
always reconcile with the flat totals in the same payload.

The binary writes only the modes `image`, `pdf`, `video` and `redact`, and those
print bare. Any other mode (a hand-edited line) is printed in quotes, with control and
format characters as `?`, so it stays on its own row and cannot pass for a real mode
or the `TOTAL` row. The JSON `mode` is verbatim.

`--by-mode` without `--ledger` is a usage error (exit 2).

## Splitting the total by session, and by model

A ledger line records who asked for the run, when the caller says so:

```bash
cheapshot --session "$MY_SESSION_ID" shot.png
cheapshot --ledger --by-session
```

`--session` takes an opaque string. cheapshot never interprets it, never sanitises it, and
writes it verbatim as a `session` key. Without the flag the key is absent, so every line
written before this existed stays byte-identical and still decodes.

```
cheapshot ledger  (2 days, by session)
  session                                 runs    inputs   image tokens   text tokens          saved     %  redactions
  (untagged)                                 1       884        1515000        194110        1320890    87         323
  578404de-9ecb-4e6d-8642-4718c9690212       1       812        1320000        115444        1204556    91          37
  TOTAL                                      2      1696        2835000        309554        2525446    89         360
```

Runs with no id group under `(untagged)` rather than being dropped or folded into an arbitrary
caller. In JSON that group's `session` is `null`, not the display string.

### Why not a model name

cheapshot does not know what a model is, and should not: the same binary serves Claude Code,
Cursor, Codex CLI and a bare shell. A session id is neutral, so the harness that *does* know
can resolve it afterwards.

The Claude Code plugin passes its session id automatically, so nothing is needed from you. A
tool on the harness side can then read the session id off each line, find that session's
transcript, and attribute the run to the model that was actually answering.

cheapshot-mcp passes `--session` too. An MCP host tells a stdio server no session id, so the
server makes a random one when it starts and tags every read with it: one id per server
process, not per conversation. A host that keeps one server running across many conversations
puts all of them under the same id. Its runs group together under that id, but nothing on the
harness side can resolve it to a transcript.

Join on the session id, never the timestamp. A clock-only join tops out near 70% on a real
ledger and can attribute a run to a session that merely overlapped it. A run that cannot be
resolved should be reported as unattributed, never guessed.

`--by-session` adds a `sessions` array to `--json`, combines with `--by-mode` and `--days`, and
without `--ledger` is a usage error (exit 2).

## How the run was asked for (`--via`)

`--via` records which caller asked for a run, as a `via` key on its ledger line:

```bash
cheapshot --via cli shot.png
```

| Value | Who passes it |
|---|---|
| `read_hook` | the Claude Code plugin's Read hook, when an agent opens an image |
| `prompt_hook` | a hook that adds text beside an image pasted into a prompt |
| `mcp` | cheapshot-mcp, on every `cheapshot_ocr` and `cheapshot_video` read |
| `cli` | a person, or a script that wants its runs told apart |
| `auto_ocr` | a hook that reads a file named by path or replaces a pasted image with text, as [`cheapshot-paste`](/cheapshot/claude-code/#pasted-images) does |

Any other value, or none after the flag, is a usage error (exit 2). `--via` is refused with
`--ledger` and `--list-rules`, which write no line. A run without it writes no `via` key, so
every older line still decodes and reads as unknown.

With `prompt_hook`, the model gets both the image and the text, so the text
saves nothing. With `auto_ocr`, the text replaces the image, so the ledger
counts a real saving, as it does for `read_hook`. `--ledger --json` carries the split:

- `saved_real`: `saved` over every line not marked `prompt_hook`, unknown included.
- `saved_alongside`: `saved` over the `prompt_hook` lines. The two add up to `saved`.
- `percent_real`: the savings rate over the lines not marked `prompt_hook` only, so the
  text beside a pasted image neither lifts nor drags it. With no `prompt_hook` line it equals
  `percent`; with nothing but `prompt_hook` lines it is 0.

`saved` and `percent` keep their meaning (every line). The plain `--ledger` text adds a
`prompt_hook` row only when such a line exists. The status line segment and the MCP
`cheapshot_ledger` text quote `saved_real` and `percent_real`, and fall back to `saved` and
`percent` on a binary from before the split. Each `--by-mode` and `--by-session` row in
`--json` carries its own `saved_real` and `percent_real`, by the same rule, and the MCP text
rows quote them; `saved` and `percent` on a row still count every line.

## Migrating from 0.4.x

Version 0.4.x wrote daily TSV files under `~/.claude/cheapshot-ledger/`. One
command imports them:

```bash
cheapshot --ledger --migrate
```

The import happens once. It leaves the TSV files in place and writes a marker
file, `migrated-tsv.json`, next to the ledger so a later `--migrate` is a no-op.
Only a real import writes the marker, so running `--migrate` before the old
files exist does not lock out a later one.

If an import stops part way (a full disk, say), run `--migrate` again: it
skips every line already in the ledger, says how many, and adds only the rest.
TSV lines that do not parse are skipped and counted in the output.

## What the numbers can't tell you

- **Every image is priced for Claude**, even when Codex or Antigravity read it.
  The ledger keeps token counts, not image sizes, so past totals can't be
  converted to Gemini or OpenAI prices. See
  [savings by vendor](/cheapshot/introduction/#savings-by-vendor).
- **Large images before 2026-12-08 are undercounted.** Until then cheapshot used
  an older rule, pixels divided by 750, after shrinking the image to 1,568 px
  ([the change](https://github.com/all-caps-dev/cheapshot/commit/82cee51699b23b2e4f0a2dbab1e29e2456848acb)).
  Old lines stay as they were recorded.
- **PDF savings are estimates.** For a PDF, the ledger counts what an agent would
  have paid to be sent the pages: each page's image, from its size, plus its
  extracted text ([how it is counted](/cheapshot/use/#output)). cheapshot 0.7.2 and
  earlier priced a page as an image alone, and those lines stay as they were
  recorded. Nobody actually sent those pages, so treat the PDF total as an
  estimate of avoided cost rather than a measurement of tokens saved. Image and
  video totals come from real frames.
