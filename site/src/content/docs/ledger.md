---
title: Ledger
description: Where the ledger lives, the shape of one line, and how to total, export, or migrate it.
---

Every run appends one JSON line to a ledger file, so the savings add up across
every screenshot, PDF and recording you ever read.

## Where it lives

If `$CHEAPSHOT_HOME` is set and not empty, the file is
`$CHEAPSHOT_HOME/ledger.jsonl`. Otherwise it is
`~/Library/Application Support/cheapshot/ledger.jsonl`.

## One line

```json
{"image_tokens":1550,"inputs":1,"mode":"image","redactions":10,"saved":1496,"text_tokens":54,"ts":"2026-09-08T01:05:35Z"}
```

`mode` is `image`, `pdf`, or `video` for a run (and `passthrough`, below). A run that mixes PDFs
and screenshots writes one line per kind. They are kept apart because the PDF
number is an estimate of what reading the pages as images would have cost, not a
measured saving, and mixing the two would quietly inflate the total.

`redactions` is the number of hits for the run, across every rule. 0.6.0 adds
24 built-in rule entries (see [Redaction](/cheapshot/redaction/)), so the same
screenshot can count more redactions than it did under 0.5.x.

A run with redaction off (`--raw`) adds `"raw":true`. A redacted run has no
`raw` key, so old and new redacted lines look the same.

Since 0.6.5, a run with any built-in rule switched off by the
[rules file or `--preset`](/cheapshot/redaction/#rules-file-version-2) adds
`rules_off`, the number of built-in rules that were off. A run with every
built-in rule on has no `rules_off` key.

Since 0.6.0 the Claude Code hook also writes a zero-token line each time it lets
the pixels through, with `mode` set to `passthrough` and a reason, never a path:

```json
{"image_tokens":0,"inputs":1,"mode":"passthrough","passthrough_reason":"allow","redactions":0,"saved":0,"text_tokens":0,"ts":"2026-11-20T00:00:00Z"}
```

`passthrough_reason` is one of `allow`, `passthrough_env`, `error`, `over_cap`
or `no_text`. These lines stay out of the savings and the `--by-mode` split.
`--ledger` counts them as `passthroughs`, counts raw runs as `raw runs`, and
prints both only when they are not zero; `--json` always carries `raw_runs` and
`passthroughs`.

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

## PDF savings are estimates

For a PDF, the ledger counts what an agent would have paid to read each page as
an image, based on the rendered pixel size of the page. Nobody actually sent
those images, so treat the PDF total as an estimate of avoided cost rather than
a measurement of tokens saved. Image and video totals come from real frames.
