---
title: Use
description: The command list, the flag groups, and the exit codes.
---

```bash
cheapshot shot.png                 # OCR one file, redacted
cheapshot report.pdf               # PDF, text layer or OCR per page
cheapshot --pages 3-5 report.pdf   # a page range
cheapshot --cleanshot              # newest CleanShot capture (falls back to ~/Desktop)
cheapshot --cleanshot 3            # newest three
cheapshot --newest ~/Desktop 2     # newest two in any folder
cheapshot --raw shot.png           # skip redaction
cheapshot --json shot.png          # structured output: text, lines with boxes, redaction counts
cheapshot --stats shot.png         # token savings to stderr
cheapshot --rules my-rules.json shot.png   # extra redaction rules
cat notes.txt | cheapshot --text - # redact text with no OCR at all

cheapshot --video screen.mp4       # screen recording to a timestamped transcript
cheapshot --ledger                 # cumulative savings across every run
cheapshot --ledger --days 7        # savings for the last week
```

`cheapshot allow <path>` lets the next Read of that image or PDF through the
[Claude Code](/cheapshot/claude-code/) plugin's hook for five minutes.

Exit codes: 0 ok, 1 an input failed (its `--json` entry carries `"error"`), 2 usage error.

Screenshots of code keep their shape: lines in a fixed-width font are wrapped in a code fence
and their indentation is rebuilt from the bounding boxes, and those regions are recognized with
language correction off so hashes and tokens are not "corrected" into words.

Custom rules are a JSON array: `[{"name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "caseInsensitive": true}]`.
They run before the built-in rules.

## Input modes

Every run starts by naming what to read. Pass one or more files directly
(`cheapshot <file.png|file.pdf> [more ...]`), or let cheapshot find them:
`cheapshot --newest [dir] [n]` takes the newest `n` files in a folder and
`cheapshot --cleanshot [n]` takes the newest `n` CleanShot captures. Two modes
skip image OCR entirely: `cheapshot --video <file.mp4>` walks a screen
recording, and `cheapshot --text <file|->` redacts text that is already text
(`-` reads stdin). `cheapshot --ledger [--json] [--migrate] [--days <n>]` reports instead of
reading anything.

## Redaction

Redaction is on by default. `--raw` turns it off and prints the OCR text as
recognized. `--rules <file>` adds your own patterns on top of the built-ins,
as JSON `[{name, pattern, caseInsensitive}]`.

## Output

`--json` emits JSON instead of plain text. `--stats` prints the token savings
to stderr, so it composes with either output form.

### JSON output

The payload is one object: `version`, `results[]`, and the run totals
`image_tokens` and `text_tokens`. Each `results[]` entry is one input:

| Field | Meaning |
|---|---|
| `file` | The input path. |
| `text` | The full text after redaction. Lines are joined by newlines, and a block read as code is wrapped in triple-backtick fence lines. |
| `image_tokens` | The estimated token cost of the image. |
| `text_tokens` | The estimated token cost of the text instead. |
| `redactions` | Map of redaction rule name to hit count. `{}` means nothing was redacted. |
| `lines[]` | Images only. One object per recognized line: `n` (1-based), `text`, `bbox`, `confidence`. |
| `error` | On a failed input, an error message. A failed entry carries only `file` and `error`. |

`bbox` is `[minX, minY, maxX, maxY]` in image pixels, top left origin.
`confidence` runs 0 to 1; lines under `--min-conf` (default `0.3`) are dropped,
from `lines[]` and from `text` alike.

Image results can also carry three more fields:

- `ocr_status`: `ok` when the pass found text, `empty` otherwise.
- `retried`: true when a second OCR pass ran (the cold start retry).
- `screenshot_like`: the image heuristic that gated that retry.

Check for the fields, not the version number. Some dev builds report
`0.6.0` without them, and `make build` reports `0.6.0+<sha>.<date>`. An image
result with empty `text` and no `ocr_status` comes from a binary that cannot
say whether OCR failed: treat it like `empty` with `retried` true. The Claude
Code hook does the same.

`empty` with `retried` true is a screenshot-like image that still read blank.
Treat it as a likely OCR failure, not as a photo with no text in it.

`ok` with `retried` true happens too. The retry also runs when a slow cold
pass (over 3 seconds) returns fewer than 85% of the lines a fast probe
counted. The text is the better of the two passes, but some lines may still
be missing.

```json
{
  "version": "0.6.0",
  "results": [{
    "file": "shot.png",
    "text": "build ok\nkey [AWS_KEY]",
    "image_tokens": 1018,
    "text_tokens": 6,
    "redactions": { "AWS_KEY": 1 },
    "lines": [
      { "n": 1, "text": "build ok", "bbox": [22, 30, 350, 54], "confidence": 1 },
      { "n": 2, "text": "key [AWS_KEY]", "bbox": [22, 90, 482, 116], "confidence": 0.5 }
    ],
    "ocr_status": "ok",
    "retried": false,
    "screenshot_like": true
  }],
  "image_tokens": 1018,
  "text_tokens": 6
}
```

PDF results carry `source` and `pages[]` in place of `lines[]` and the three
OCR status fields. `source` is an object: `path`, `sha256` and `pages` (the
document's page count). Each `pages[]` entry has `n`, `lane` (`text` or
`scan`), `width` and `height` (the page rendered at 2x, in pixels) and its own
`lines[]`. On a text lane page, `bbox` is in PDF points and `confidence` is
always `1`. On a scan lane page, `bbox` is in pixels of the 2x render. See
[PDF](/cheapshot/pdf/).

:::tip
Layout question, no pixels? Compare `lines[].bbox`: find the line you care
about, then the lines whose boxes sit next to it or under it. Arrows and shapes
are not text, so this is inference from word positions, not sight. Say so when
you answer.
:::

A `redactions` count above 0 means the image held a secret: use the `text`,
and never send that image's pixels to a model. The pixels carry the secret
the redaction hid.

The converse is not true. `redactions: {}` does not make the pixels safe.
Lines under `--min-conf` are dropped before redaction, so they are never
checked, and neither is text that OCR did not see. `cheapshot mask` paints lines
under the floor as well as redacted ones, but it finds them with the same OCR,
so it cannot cover text OCR missed, and on an image that read blank it paints
nothing. Have a person look at the masked copy before it is shared.

`cheapshot mask` paints every line a hit touches, including a custom rule
whose match spans three or more lines, a rule that names a blank line, and a
two-line secret with a blank OCR line between its halves, or with a line OCR
read under the confidence floor between them (the text output drops that line
before redacting, so it matches across it); a blank or faint line inside a hit
is painted too. A faint line can also change the reading order (a faint glyph
between two panes can merge them into one column), so mask also reads each
pass sorted without its faint lines, and the text output's own lines. Mask
matches the text output when both use the same `--min-conf`. When the lines
left showing do not all come through the
redaction unchanged, it paints every line with text on it; when the stretch
between the first and last changed line is too long to line up (more than
about 2,000 lines), it paints every line in it, blank ones included. Version
0.6.0 and earlier painted none of those multi-line cases: the text output
redacted them, and the masked copy left them showing.

On a page whose redaction removed lines, a line that contains a placeholder a
rule writes (such as `[EMAIL]`) and sits next to a painted line is painted too,
since it may be part of the same match. Known limit: with identical copies
of a line around a hit (three or more, or two when a line of the hit reads like
the rule's placeholder), the copy painted may not be the one
the hit took; what shows is then exactly what the text output shows.

The text output adds its own ``` lines around a fenced (monospace) run, and mask
reads the page with those lines in, exactly as the text output prints it. So a
custom rule that consumes or names a fence line (such as
`alpha\n[^\n]*\ncharlie`, with `alpha` outside the fence and `charlie` inside
it), or that starts or ends with a newline at the first or last line of a
fenced run (such as `bravo\n` when `bravo` is the run's last line), is painted
as it is redacted. A fence line is not in the image, so a hit that touches one
also paints the lines on both sides of that fence.

## Recognition

`--min-conf <f>` sets the confidence floor for a recognized line; the default
is `0.3`. Lines below it are dropped.

## PDF

`--pages <N|N-M>` limits a PDF to one page or a range. The default is all
pages.

`--force-ocr` OCRs every PDF page and ignores its text layer. Without it, a
page keeps its text layer only when the layer agrees with an OCR of the page.
See [PDF](/cheapshot/pdf/).

## Video

`--scene <f>` is the scene-change threshold that decides when a new frame is
worth reading, default `0.25`. `--max-frames <n>` caps how many frames a
recording contributes, default `200`. `--dedupe <f>` drops a screen that is at
least this similar to the one before it, default `0.90`.

## Ledger

`--ledger` prints the cumulative savings across every run. `--no-ledger` runs
without recording this one. `--version` prints the version and exits.
