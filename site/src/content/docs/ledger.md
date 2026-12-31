---
title: Ledger
description: See how many image tokens cheapturn has saved you, what the numbers mean, and where the record is kept.
---

To see what cheapturn has saved you, run this in Terminal:

```bash
cheapturn --ledger
```

The ledger is the record, kept on your Mac, of every read and its saving. It holds
counts. It never holds the text of your images or their file names.

You can also ask Claude: "How many tokens has cheapturn saved?"

## Reading it

| Command | What it does |
|---|---|
| `cheapturn --ledger` | Shows the total since your first read |
| `cheapturn --ledger --days 7` | Shows the last seven days |
| `cheapturn --ledger --by-mode` | Splits the total into images, PDFs and video |
| `cheapturn --ledger --by-session` | Splits the total by session |
| `cheapturn --ledger --json` | Prints the totals as JSON. Works with the options above |
| `cheapturn --no-ledger shot.png` | Reads a file without recording it |

What each row means:

| Row | Meaning |
|---|---|
| `runs` | How many times cheapturn read something |
| `inputs` | How many files it read. A video counts one for each frame |
| `image tokens` | What the pictures would have cost if the agent had read them as images |
| `text tokens` | What the text cost instead, estimated at about four characters per token |
| `saved` | Image tokens minus text tokens, added up. A read whose text costs more counts as 0 |
| `redactions` | How many secrets and personal details were replaced with a label |
| `raw runs` | Reads with redaction off |
| `passthroughs` | Times the model got a picture instead of text. Not part of `saved` |
| `masked images` | The passthroughs that were [masked copies](/redaction/#masked-images) |
| `prompt_hook` | Savings from text added beside a picture. [Not a real saving](#how-the-run-was-asked-for---via) |

The last four rows show only when there is something to count. `raw runs` and
`passthroughs` show together. A read that mixes images
and PDFs counts as two runs.

To keep the last seven days in view while you work, add the Claude Code
[status line](/claude-code/#status-line).

## Splitting the total by mode

Split the total before you quote it. The three kinds of read are not comparable.

```bash
cheapturn --ledger --by-mode
```

```text wrap=false
cheapturn ledger  (10 days, by mode)
  mode        runs    inputs   image tokens   text tokens          saved     %  redactions
  video        939     68275      125892675       8203393      117689282    93        2923
  image       1082      1096        1769456        249533        1541275    87         323
  pdf           18        18          96626         42203          54423    56           3
  TOTAL       2039     69389      127758757       8495129      119284980    93        3249
```

- **Images** are close to a real saving. You would have given that screenshot to a
  model.
- **Video** usually is not. Nobody would have sent those 68,275 frames one by one. It
  shows what you can now do, not money you saved.
- **PDFs** are an estimate. [Why](#what-the-numbers-cant-tell-you).

Don't add video to the others when you talk about cost.

## Splitting the total by session

```bash
cheapturn --ledger --by-session
```

```text wrap=false
cheapturn ledger  (2 days, by session)
  session                                 runs    inputs   image tokens   text tokens          saved     %  redactions
  (untagged)                                 1       884        1515000        194110        1320890    87         323
  578404de-9ecb-4e6d-8642-4718c9690212       1       812        1320000        115444        1204556    91          37
  TOTAL                                      2      1696        2835000        309554        2525446    89         360
```

- **Claude Code:** when Claude opens a file by path, the plugin records the Claude Code
  session id. You don't set anything up.
- **Other apps, through the [MCP server](/mcp/):** the id is random. It covers
  everything since the app started the server, which can be many conversations.
- **`(untagged)`:** reads that came with no id, such as a screenshot you paste into Claude
  Code.

To tag your own reads, pass any text as the id. It is saved exactly as you type it, so
don't put anything private in it.

```bash
cheapturn --session "$MY_SESSION_ID" shot.png
```

## What the numbers can't tell you

- **It is not your whole AI bill.** The ledger counts image tokens, on what cheapturn
  read.
- **Every image is priced for Claude**, even when Codex or Antigravity read it.
  The ledger keeps token counts, not image sizes, so past totals can't be
  converted to Gemini or OpenAI prices. See
  [savings by vendor](/introduction/#savings-by-vendor).
- **PDF savings are estimates.** The ledger counts what an agent would have paid to be
  sent the pages: each page's image plus its text
  ([how it is counted](/use/#output)). Nobody sent those pages. Cheapturn 0.7.2 and
  earlier counted a page as an image alone, and those lines stay as they were recorded.
- **Large images before 2026-12-08 are undercounted.** Until then cheapturn used
  an older rule: pixels divided by 750, after shrinking the image to 1,568 px.
  Old lines stay as they were recorded.

## Where it lives

```text
~/Library/Application Support/cheapshot/ledger.jsonl
```

The folder has cheapturn's old name. If you set `CHEAPSHOT_HOME`, the file is
`$CHEAPSHOT_HOME/ledger.jsonl` instead.

## What gets recorded

| You run | Lines added |
|---|---|
| A read of images, PDFs, or both | One for the images and one for the PDFs |
| A read of a video | One |
| `cheapturn redact` | One, with zero tokens |
| A read of a text file, or `cheapturn --text` | None, unless you add [`--cost-of`](#text-with-a-known-source---cost-of) |
| `cheapturn mask` in a terminal | None |
| Anything with `--no-ledger` | None |

## Migrating from 0.4.x

Version 0.4.x kept its record in daily TSV files under `~/.claude/cheapshot-ledger/`.
Import them once:

```bash
cheapturn --ledger --migrate
```

Your old files stay where they are. If the import stops partway, run it again: it adds
only what is missing. It skips lines it can't read and says how many. After an
import that found at least one good line, it writes `migrated-tsv.json` next to the ledger,
so running it again adds nothing.

## Details

The rest of this page is for people who write scripts and hooks.

### One line

The ledger has one JSON object per line:

```json
{"image_tokens":1550,"inputs":1,"mode":"image","redactions":10,"saved":1496,"text_tokens":54,"ts":"2026-09-08T01:05:35Z"}
```

| Key | Meaning |
|---|---|
| `ts` | When, in UTC |
| `mode` | `image`, `pdf`, `video`, `redact` or `passthrough` |
| `inputs` | Files read. For a video, frames. For `redact`, copies written |
| `image_tokens`, `text_tokens`, `saved` | As in [the table above](#reading-it). `saved` is never below 0 |
| `redactions` | Hits across every rule. A new built-in rule can raise it for the same screenshot |
| `raw` | `true` when redaction was off (`--raw` or `cheapturn redaction off`) |
| `rules_off` | How many built-in rules were switched off by a [rules file or `--preset`](/redaction/#rules-file-version-2) |
| `rules_ignored_keys` | How many unknown keys your default `rules.json` had. A misspelled `rules` drops every custom rule |
| `session` | The id passed with `--session` |
| `via` | [How the run was asked for](#how-the-run-was-asked-for---via) |
| `passthrough_reason` | [Why a picture went through](#pictures-that-went-through) |

The first seven keys are always there. The others appear only when they apply.

### Totals as JSON

`--ledger --json` always carries `raw_runs`, `passthroughs` and `masked_images`, even at
0. Some options add a key:

| Option | Adds |
|---|---|
| `--days 7` | `"window_days": 7` |
| `--by-mode` | A `modes` array, one object per mode |
| `--by-session` | A `sessions` array. Reads with no id have `"session": null` |

`--by-mode`, `--by-session`, `--days` and `--migrate` need `--ledger`. Without it they are
usage errors (exit 2).

In the printed tables, a mode cheapturn doesn't write itself is shown in quotes, and
control characters are shown as `?`. The JSON has both unchanged.

### Pictures that went through

When a plugin lets a picture reach the model, it adds a line with zero tokens and a
reason. One case is not recorded: when a plugin asks you whether to send a file as it is,
it can't see your answer.

```json
{"image_tokens":0,"inputs":1,"mode":"passthrough","passthrough_reason":"allow","redactions":0,"saved":0,"text_tokens":0,"ts":"2026-11-20T00:00:00Z"}
```

| Reason | What happened |
|---|---|
| `allow` | You approved the original with `cheapturn allow` |
| `originals` | You approved the original with `#originals` and its code. One line per image |
| `masked` | Claude got a masked copy (`#pixels`). With `raw` set to `true`, redaction was off and nothing was covered, so it is not in `masked images` |
| `no_text` | Cheapturn found no text in the image |
| `passthrough_env` | `CHEAPSHOT_PASSTHROUGH=1` was set |
| `error` | Only older plugins wrote this, for a missing image |
| `over_cap` | Only older plugins wrote this, for a PDF over the page limit |

These lines are never part of the savings, the runs, or the two splits.

A hook can add such a line itself. Use one of the reasons above, first. Any other reason
is a usage error (exit 2).

```bash
cheapturn --note-passthrough <reason> [--via <how>] [--session <id>]
```

Never pass a file path as the session id: it is saved as you give it.

### Text with a known source (`--cost-of`)

`cheapturn --text` hides secrets in text you already have, so there is no saving to
record. If that text came out of an image or a PDF another way, such as `pdftotext`, name
the file with `--cost-of`. Cheapturn then records the saving:

```bash
pdftotext report.pdf - | cheapturn --text - --cost-of report.pdf --via auto_ocr
```

- **For a PDF,** the image tokens are the sum over its pages: each page's image, at most
  1,568 tokens on every model, plus the text stored in the PDF ([how it is
  counted](/use/#output)). `--pages N` or `--pages N-M` counts only those pages.
- **For an image,** they are what the image costs at its size.
- **Nothing is read with OCR,** and nothing uses the network.
- **`--stats`** prints the saving:
  `cheapturn: 1 pdf(s)  32311 image tokens -> 9957 text tokens  (saved 22354, 69%)`.

The text is always printed, even when the cost can't be worked out. The exit code tells
you which happened:

| Exit code | Meaning |
|---|---|
| 0 | The text was printed and the saving worked out and recorded. A warning says if the ledger could not be written. With `--no-ledger`, nothing is recorded |
| 1 | No text was printed, because the text could not be read |
| 2 | Usage error: `--cost-of` without `--text` or with `--ledger`, or `--pages` with a file that is not a PDF |
| 3 | The text was printed, but no saving was recorded |

Exit 3 has one of these causes. A warning names it, and `--json` adds it as `cost_error`:

- The cost file is missing, or is not an image or a PDF.
- The PDF is locked, a page has an invalid size, or `--pages` asks for pages it doesn't
  have.
- The text is empty, as when `pdftotext` fails or the PDF is a scan. With `--no-ledger`
  this is not an error: you get the cost and exit 0.

### How the run was asked for (`--via`)

`--via` records who asked for a read:

```bash
cheapturn --via cli shot.png
```

| Value | Who passes it |
|---|---|
| `read_hook` | A plugin such as the Claude Code one, when the agent opens a file by path |
| `auto_ocr` | A hook that replaces a pasted image with text, as [`cheapshot-paste`](/claude-code/#pasted-images) does, or reads a file named by path |
| `mcp` | cheapturn-mcp, on every image, PDF and video read |
| `cli` | A person, or a script that wants its reads told apart |
| `prompt_hook` | A hook that adds text beside a pasted image |

Any other value is a usage error (exit 2). So is `--via` with `--ledger` or
`--list-rules`.

With `prompt_hook` the model gets the picture and the text, so nothing is saved.
`--ledger --json` keeps that apart:

| Key | Counts |
|---|---|
| `saved`, `percent` | Every line |
| `saved_real`, `percent_real` | Every line except `prompt_hook`. Reads with no `--via` count as real |
| `saved_alongside` | Only the `prompt_hook` lines |

The status line and the MCP `cheapshot_ledger` tool show the real numbers. Each row of
`--by-mode` and `--by-session` in the JSON has its own `saved_real` and `percent_real`.

### Matching a session to a model

Cheapturn doesn't know which model asked. To find out, look up the session id in Claude
Code's own transcripts. Don't match on time: that finds only about 70% on a real ledger, and
it can pick the wrong session. If an id has no match, report it as unknown. Ids from the
MCP server are random and match no transcript.
