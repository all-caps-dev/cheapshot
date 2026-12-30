---
title: Use
description: The cheapturn command in the terminal, its options, and the exit codes.
---

This page is for the `cheapturn` command in a terminal. If you use the plugin in
the Claude desktop app, you do not need it: give Claude the path of a screenshot,
as on the [install page](/install/#try-it).

Most runs are one command and a file:

```bash
cheapturn shot.png                 # OCR one file, redacted
cheapturn report.pdf               # PDF, text layer or OCR per page
cheapturn --pages 3-5 report.pdf   # a page range
cheapturn --cleanshot              # newest CleanShot capture (falls back to ~/Desktop)
cheapturn --cleanshot 3            # newest three
cheapturn --newest ~/Desktop 2     # newest two in any folder
cheapturn --raw shot.png           # skip redaction for this run
cheapturn redaction off            # skip it for every run, until: cheapturn redaction on
cheapturn --json shot.png          # structured output: text, lines with boxes, redaction counts
cheapturn --stats shot.png         # token savings to stderr
cheapturn --rules my-rules.json shot.png   # extra redaction rules
cheapturn --preset secrets-only shot.png   # only keys, tokens and passwords
cheapturn --list-rules            # the built-in rules, on or off
cheapturn mask shot.png           # a copy with redacted lines painted black
cheapturn redact --beside shot.png # the same for images and PDFs, next to the original
cat notes.txt | cheapturn --text - # redact text with no OCR at all
cheapturn --clipboard             # the copied file or image
cheapturn --clipboard --clipboard-out   # and put the redacted result back

cheapturn --video screen.mp4       # screen recording to a timestamped transcript
cheapturn --ledger                 # cumulative savings across every run
cheapturn --ledger --days 7        # savings for the last week
```

`cheapturn allow <path>` lets the next Read of that image or PDF through the
[Claude Code](/claude-code/) plugin's hook for five minutes.

Two forms are plumbing for the plugin's `#pixels` hooks, not for typing:
`cheapturn prompt-pixels [--cwd <dir>] [--session <id>] [--tool <name>]` reads a
prompt on stdin, writes a masked copy and a one-time ticket for each image it
names after `#pixels`, and prints one JSON line; `cheapturn mask --redeem <path>
[--via <how>] [--session <id>] [--sha256] [--sealed]` uses that ticket once and prints the copy's
path (with `--sha256`, the ticket's hash of the copy on a second line). It uses only a ticket
that carries cheapturn's seal; `--sealed` makes a binary too old to check that refuse. Neither ever allows the original. `CHEAPSHOT_NO_PIXELS=1` turns both off.
`cheapturn warm` is the plugin's too: it loads Vision's models ahead of a read.

`cheapturn setup` connects cheapturn to Claude Code ([install page](/install/)). It exits
0 when you are protected and 1 when you are not yet, with the reason.

Exit codes: 0 ok, 1 an input failed (its `--json` entry carries `"error"`), 2 usage error,
3 a `--clipboard` read that stayed blank (see [Clipboard](#clipboard)), a `--clipboard-out` masked
copy OCR could not prove safe, a copy `cheapturn redact` refused, a failed `cheapturn warm`, or a
`--text --cost-of` run that could not be priced (the text still prints).

Screenshots of code keep their shape: lines in a fixed-width font are wrapped in a code fence
and their indentation is rebuilt from the bounding boxes, and those regions are recognized with
language correction off so hashes and tokens are not "corrected" into words.

Custom rules are a JSON array: `[{"name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "caseInsensitive": true}]`.
They run before the built-in rules. The file can also be a version 2
object that switches built-in rules off; see [Redaction](/redaction/#rules-file-version-2).

## Input modes

Every run starts by naming what to read. Pass one or more files directly
(`cheapturn <file.png|file.pdf> [more ...]`), or let cheapturn find them:
`cheapturn --newest [dir] [n]` takes the newest `n` PNG, JPEG, WebP, GIF or PDF
files in a folder and `cheapturn --cleanshot [n]` takes the newest `n` CleanShot
captures of those types. Two modes
skip image OCR entirely: `cheapturn --video <file.mp4>` walks a screen
recording, and `cheapturn --text <file|->` redacts text that is already text
(`-` reads stdin); `--cost-of <file>` with it names the image or PDF the text came
from and writes one ledger line pricing that file from its sizes alone (see
[Ledger](/ledger/#text-with-a-known-source---cost-of)). A text file named like any other input (`cheapturn notes.txt`,
or any extension macOS types as text) is read the same way, with no OCR; a
name that is not a PDF or text still goes to the image decoder. macOS types
`.ts` as an MPEG-2 transport stream, so a TypeScript file named `.ts` goes to
the image decoder and fails; use `cheapturn --text` for it. Text is read as
NUL-free UTF-8, or as UTF-16 when the file opens with a byte order mark, as Windows
tools write it, and `--text <file>` and `--text -` read it the same way. Input
with no UTF-16 mark that contains a NUL byte or invalid UTF-8 is refused with exit 1: stdin
fails with `cannot read stdin`, `--text <file>` with `cannot read <file>`, and a file named as
input with `cannot read text`. Convert unmarked UTF-16 first, for example with
`iconv -f UTF-16LE -t UTF-8` (a NUL after every letter means UTF-16; do not use `tr` on
it, because that splits each letter onto its own line and no rule matches). Turn NUL record
separators, as from `env -0` or `find -print0`, into line breaks with `tr '\0' '\n'`
(deleting them glues records together, which can hide a key from rules that match whole words).
A symlink is typed by the file it points at, not by its own name.
A text file over 50 MB is refused before it is read (`text file too
large`, exit 1); pass it to `cheapturn --text` instead. An RTF, HTML or XML
file read by name (either way) is also redacted as decoded text: when a secret
in it is written with a character reference or an RTF escape, or split by a
tag, comment, CDATA section or RTF group, the output is the redacted decoded
text (for HTML and XML with an escape only, the source with its references
decoded); otherwise it is the source, redacted as before. Stdin (`--text -`)
has no name and reads as plain text. `--no-text-files`
sends text names to the image decoder as well (cheapturn-mcp passes it, so its
tool reads images and PDFs only). `--clipboard` keeps its own reader. `cheapturn --ledger [--json] [--migrate] [--days <n>] [--by-mode] [--by-session]` reports instead of
reading anything. `cheapturn --clipboard` reads what you copied
(below), and `cheapturn --list-rules` lists the built-in rules.

### Clipboard

`cheapturn --clipboard` reads the one file copied in Finder (an
image or a PDF), else the image on the clipboard (PNG, TIFF, JPEG or HEIC), and
prints the redacted text with the same counts, JSON and ledger line as a file
read. In `--json` the entry has `"file": "clipboard"` and `"source": "image"`
or `"file_url"`; a copied PDF puts its hash and page count under `"document"`,
never its path. macOS only.

Clipboard text is never read: use `pbpaste | cheapturn --text -` for that.
`--raw` is a usage error with it (only
[`cheapturn redaction off`](/redaction/#turn-redaction-off) turns its redaction off), and so are files,
`--pages` and the other input modes. Blank text is a failure, stricter than a
file read: exit 1, or exit 3 when a screenshot-like image is still blank after
the retry (likely a cold start, so try again).

Add `--clipboard-out` to put the result back as the clipboard's only item, the
same type as the input. An image, copied bytes or a copied image file, goes
back as a masked PNG from the same masker as [`cheapturn mask`](#masked-copy).
A copied PDF goes back as its redacted text. Without `--clipboard-out` the
clipboard is never written.

`--clipboard-out` leaves the clipboard untouched when the read fails or is
blank, when the clipboard changed during the read, or when masking hits an
error (exit 1), and when OCR cannot prove the masked copy safe (exit 3: a blank
screenshot, where a retry may work, or text still showing after three mask
rounds, which a retry usually repeats). The one exception is a failed write,
whose message says the original is gone. Once the clipboard is written the run
exits 0. `--min-conf` can only raise the floor with it.

:::caution
Clipboard history tools and Universal Clipboard may still hold the original.
:::

## Redaction

Redaction is on by default. `--raw` turns it off and prints the OCR text as
recognized. `--rules <file>` adds your own patterns on top of the built-ins,
as JSON `[{name, pattern, caseInsensitive}]`.

- `--preset <name>` uses that preset for one run instead of the rules file's:
  `everything` (the default), `secrets-only` (keys, tokens and passwords only),
  or one the file defines. An unknown name exits 2, and so does `--preset` with
  `--raw`, which runs no rule.
- `--all-rules` ignores every preset and switch in the rules file, so every
  built-in rule runs. Custom rules still apply.
- `--list-rules [--json]` lists the built-in rules with their group and whether
  each is on, off or partial under the current file and `--preset`.

A run with any built-in rule off says so: one stderr line, a `rules` key in
`--json`, and `rules_off` on the
[ledger](/ledger/) line. See
[Rules file version 2](/redaction/#rules-file-version-2).

## Output

`--json` emits JSON instead of plain text. `--stats` prints the token savings
to stderr, so it composes with either output form.

The two totals count different things. The `--json` run totals add up every
result, text files read in the file lane included. The token figures on the
`--stats` line count only images and PDFs, the inputs where OCR saved image
tokens, as the ledger does (the `--stats` input count still includes text files): a text file costs its text either way, so it saves nothing.

Image and video token figures count at the high tier by default: an image costs
`ceil(width / 28) x ceil(height / 28)` tokens after Claude's downscale, up to
4,784 tokens on Claude 4.7 and later models
([Anthropic](https://platform.claude.com/docs/en/build-with-claude/vision#evaluate-image-size)).
`CHEAPSHOT_IMAGE_TIER=standard`
counts at the older tier instead, up to 1,568 tokens on Claude 4.6 and earlier.
The accepted values are `high` (the default) and `standard`, in any case; unset
or empty counts at high. Any other value prints one warning line on stderr and
falls back to counting images and video at high. Gemini and OpenAI count images
differently: see [savings by vendor](/introduction/#savings-by-vendor).

A PDF page counts by Anthropic's rule for PDFs
([PDF support](https://platform.claude.com/docs/en/build-with-claude/pdf-support#estimate-your-costs), pages read 2026-12-21):
the page's image, at most 1,568 tokens on every model, plus the text extracted
from the page. Cheapturn estimates that text from the PDF's own text layer, at
four characters per token; a page with no text layer adds only its image. The
image is an estimate too: Anthropic says pages are drawn "at dimensions you don't
control" ([source](https://platform.claude.com/docs/en/build-with-claude/vision-coordinates#oversized-image-error)),
so cheapturn assumes twice the page's size in points, which puts a Letter
page at 1,496 tokens. If the API renders pages smaller, the real saving is lower.
`CHEAPSHOT_IMAGE_TIER` does not change PDF figures. This rule came in
cheapturn 0.7.3 (#398); 0.7.2 and earlier count a page as an image alone.

### JSON output

The payload is one object: `version`, `results[]`, the run totals
`image_tokens` and `text_tokens`, each the sum over `results[]`, and
`redacted`: `true` when redaction ran, `false` for a `--raw` run, whose `text`
is the OCR text as recognized. While
[`cheapturn redaction off`](/redaction/#turn-redaction-off) is in
effect, `redacted` is `false` and `redaction_switch` is `"off"`; the key is
absent otherwise. `redacted` is on every payload, so treat a
payload without it (a binary older than 0.7.1) as unknown, not as redacted.
`true` says redaction ran, not that every rule did: see the `rules` key below.
Each `results[]` entry is one input:

| Field | Meaning |
|---|---|
| `file` | The input path. |
| `text` | The full text after redaction. Lines are joined by newlines, and a block read as code is wrapped in triple-backtick fence lines. |
| `image_tokens` | The estimated token cost of the image, or of a PDF's pages: each page's image plus its own text. |
| `text_tokens` | The estimated token cost of the text instead. |
| `redactions` | Map of redaction rule name to hit count. `{}` means nothing was redacted. |
| `lines[]` | Images only. One object per recognized line: `n` (1-based), `text`, `bbox`, `confidence`. |
| `error` | On a failed input, an error message. A failed entry carries only `file` and `error`. |

`bbox` is `[minX, minY, maxX, maxY]` in image pixels, top left origin.
`confidence` runs 0 to 1; lines under `--min-conf` (default `0.3`) are dropped,
from `lines[]` and from `text` alike. It is `null` when OCR gave a NaN or
infinite score. A `bbox` with no usable edges reads `[0, 0, 0, 0]`.

Image results can also carry four more fields:

- `ocr_status`: `ok` when the pass found text, `empty` otherwise.
- `retried`: true when a second OCR pass ran (the cold start retry).
- `screenshot_like`: the image heuristic that gated that retry.
- `thin`: true when the page printed left too much of the text a fast probe
  saw unread. Some lines are missing. Read it on its own: it can be true with
  `retried` false, when a tall image's banded read was full but cheapturn
  printed the unbanded page instead. Newer than the other three: a result
  without it comes from an older binary.

Check for the fields, not the version number. A binary built with `make build`
reports `<version>+<sha>.<date>`. An image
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
  "version": "0.7.1",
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
    "screenshot_like": true,
    "thin": false
  }],
  "image_tokens": 1018,
  "text_tokens": 6,
  "redacted": true
}
```

PDF results carry `source` and `pages[]` in place of `lines[]` and the four
OCR status fields. `source` is an object: `path`, `sha256` and `pages` (the
document's page count). Each `pages[]` entry has `n`, `lane` (`text` or
`scan`), `width` and `height` (the page rendered at 2x, in pixels) and its own
`lines[]`. On a text lane page, `bbox` is in PDF points and `confidence` is
always `1`. On a scan lane page, `bbox` is in pixels of the 2x render. See
[PDF](/pdf/).

:::tip
Layout question, no pixels? Compare `lines[].bbox`: find the line you care
about, then the lines whose boxes sit next to it or under it. Arrows and shapes
are not text, so this is inference from word positions, not sight. Say so when
you answer. [What line boxes can and can't
show](/claude-code/#layout-hints-and-when-to-use-pixels) has the list.
:::

A run with any built-in rule switched off adds a top-level
`rules` key, `{"preset", "disabled"}`, beside `results[]`, plus `"partial"`
when a rule still on catches less, such as `{"BANK_ACCT": "no MICR cue"}` with
`ROUTING` off.
A run with every built-in rule on has no `rules` key, so its output is
unchanged. A [clipboard](#clipboard) read has `"file": "clipboard"` and a
`source` of `image` or `file_url`.

A `redactions` count above 0 means the image held a secret: use the `text`,
and never send that image's pixels to a model. The pixels carry the secret
the redaction hid.

The converse is not true. `redactions: {}` does not make the pixels safe.
Lines under `--min-conf` are dropped before redaction, so they are never
checked, and neither is text that OCR did not see. `cheapturn mask` paints lines
under the floor as well as redacted ones, but it finds them with the same OCR,
so it cannot cover text OCR missed, and on an image that read blank it paints
nothing. Have a person look at the masked copy before it is shared.

## Masked images

In Claude Code, type `#pixels` after Claude reads an image, or `#pixels shot.png`
to pick one. Claude gets a masked copy, once, within five minutes. The steps are
on the [Claude Code page](/claude-code/#masked-images).

> **Would `#pixels` show secrets?** Mostly no. `#pixels` sends a masked copy: every secret its rules catch in the image is covered with a black box before the model sees it. All of this is with redaction on: after [`cheapturn redaction off`](/redaction/#turn-redaction-off), nothing in the copy is covered.
>
> What can still show:
> 1. Text Vision didn't read: tiny, blurry, rotated or low-contrast text, or handwriting.
> 2. Secrets that aren't text: QR codes, barcodes, a face or a signature.
> 3. Text the redaction rules don't treat as a secret: a password with no recognizable shape and no label next to it.
>
> What the plugin won't do:
> - The original image never goes out with `#pixels`; only the masked copy does.
> - `#pixels raw` does not send the original on its own. Claude gets a masked copy, and you get the command to approve the original. In Claude Code, the plugin releases raw pixels only for an approval cheapturn recorded: `cheapturn allow` run in a terminal, or `#originals` and then the code it shows. Claude can also get the original without one, for example: a photo cheapturn finds no text in, a PDF you answer Yes for when Claude Code asks, a PDF while jq is missing, and any file while `CHEAPSHOT_PASSTHROUGH=1` is set.
> - With tickets, a masked copy goes out only after `#pixels` was typed or `cheapturn mask` was run in a terminal.
>
> These are limits on the plugin, not a sandbox. They do not hold for an agent that can run any command as you, change files outside your project without asking, or send prompts into your session and read the replies.

See [redaction limits](/redaction/#masked-images), including what a shell outside a sandbox can still do.

## Masked copy

`cheapturn mask [--out <f.png>] <image>` writes a copy of the image with every
redacted or low-confidence line painted black and prints its path. The default folder
is `cheapshot-masked/` in the cheapturn folder (`$CHEAPSHOT_HOME`, else
`~/Library/Application Support/cheapshot`); before 0.7.2 it was
`$TMPDIR/cheapshot-masked/`. An agent shell whose sandbox may write only
`$TMPDIR` can no longer run `cheapturn mask` without `--out`: run it in your own
terminal. Mask always runs every built-in rule, whatever
the rules file's preset or switches say. It does not take PDFs; use
[`cheapturn redact`](#redacted-copies) for those.

- The copy is mode 0600, in the default folder and at `--out` alike.
- Each run without `--out` deletes copies in the default folder older than 1
  hour. An `--out` folder is never swept.
- Run in a foreground terminal, mask also writes a one-time `#pixels` ticket
  for the copy, so the plugin can show that copy once. Its output is
  unchanged, and a ticket it cannot write is a note on stderr, not a failure.
- Mask refuses to run when that `cheapshot-masked/` folder is a symlink, not a
  folder, owned by another user, or not mode 0700. The error gives the `chmod`
  that fixes it.
- Mask and allow refuse to add an entry when the grants folder
  (`grants/` in the cheapturn folder, where the entries live) fails the same
  checks, and write nothing anywhere else.
- Mask refuses to write a copy or add an allow entry when a screenshot-like
  image, or one OCR had to retry, reads blank with nothing to
  paint, when the read is `thin`, when the full read of the original or a
  re-read of the masked copy comes back blank or short even after one more
  try, or when flagged text still shows after three rounds of painting. It
  exits 1 with the usual `--json` error object. A blank photo or small image
  that read on the first try is still copied.
- Mask also reads a built-in check page whose rows it knows (once per run;
  a `#pixels` run of several images reads it once a minute at most) and
  refuses with an error starting `Vision degraded on this Mac` when Vision
  leaves a row of it unread or fails. A degraded Vision (for example on a
  nearly full disk, where macOS keeps purging its compiled text models) can
  drop rows from a read with no error. Free disk space or restart, then retry.
  `--clipboard-out` exits 3 for it and leaves the clipboard alone. The check
  catches a Vision that misreads its page, not every degradation.
- Every line the fast OCR pass reads at the confidence floor, with a letter or
  digit, that the full read leaves less than half covered is painted, and so
  is every rule hit in the fast pass's text.

`cheapturn mask` paints every line a hit touches, including a custom rule
whose match spans three or more lines, a rule that names a blank line, and a
two-line secret with a blank OCR line between its halves, or with a line OCR
read under the confidence floor between them (the text output drops that line
before redacting, so it matches across it); a blank or faint line inside a hit
is painted too. A faint line can also change the reading order (a faint glyph
between two panes can merge them into one column), so mask also reads each
pass sorted without its faint lines, and the text output's own lines. A key
and its value that OCR read as two boxes on one row are both painted, read
with the same keyed rules as the text output (see
[Redaction](/redaction/#no-rule-spans-a-line)), and a reading a
banded read set aside is read with the boxes beside it on its row. Mask also
paints the whole box of every line the text output's own redaction changed, so
a line the text output hides is painted however its hit was joined. Mask
matches the text output when both use the same `--min-conf`. When the lines
left showing do not all come through the
redaction unchanged, it paints every line with text on it; when the stretch
between the first and last changed line is too long to line up (more than
about 2,000 lines), it paints every line in it, blank ones included.

On a page whose redaction removed lines, a line that contains a placeholder a
rule writes (such as `[EMAIL]`) and sits next to a painted line is painted too,
since it may be part of the same match. Known limit: when a page repeats a
line, some of its text may still show. Look at the copy before you share it.

The text output adds its own ``` lines around a fenced (monospace) run, and mask
reads the page with those lines in, exactly as the text output prints it. So a
custom rule that consumes or names a fence line (such as
`alpha\n[^\n]*\ncharlie`, with `alpha` outside the fence and `charlie` inside
it), or that starts or ends with a newline at the first or last line of a
fenced run (such as `bravo\n` when `bravo` is the run's last line), is painted
as it is redacted. A fence line is not in the image, so a hit that touches one
also paints the lines on both sides of that fence.

## Redacted copies

`cheapturn redact` writes a copy of each image or PDF with every redacted line
painted black. The original is never changed.

```bash
cheapturn redact --beside shot.png
```

```bash
cheapturn redact --out-dir ~/Desktop/redacted report.pdf
```

Say where the copies go: `--beside` puts each one next to its original, and
`--out-dir <dir>` puts them all in one folder. `shot.png` becomes
`shot-redacted.png`. A type cheapturn can read but not write, such as WebP, comes
out as PNG.

A PDF copy is pictures of the pages. Search, copy and screen readers find no text
in it.

- `--on-clash suffix|skip|error` says what to do when the name is taken. The
  default, `suffix`, adds `-2`, `-3` and so on.
- `--dry-run` names each copy and writes nothing.
- `--quality <f>` sets JPEG and HEIC quality, 0.5 to 1. The default is 0.9, or
  0.85 for the page pictures of a PDF.
- `--pages <N|N-M>`, `--max-pages <n>` (default 200) and `--dpi <n>` (36 to 600,
  default 144) are for PDFs. A PDF with more chosen pages than `--max-pages`
  fails.
- `--rules`, `--min-conf`, `--json` and `--no-ledger` work as on a read, but
  `--min-conf` can only raise the floor.

Look at a copy before you share it: text OCR missed is not covered. The run exits
3 when cheapturn refused a copy, and nothing is written for that file.

## Recognition

`--min-conf <f>` sets the confidence floor for a recognized line; the default
is `0.3`. Lines below it are dropped.

A tall image is read in overlapping bands. When two bands read the same flat
line (a box with no width or no height), it prints once: the repeat is dropped
when a reading that stays has the same text, covers its box and is at least as
confident. A copy shifted by a pixel or two stays, and redaction covers both.

### Speed and memory

On an image taller than 512 px, cheapturn starts a helper copy of itself, and
the two read the bands side by side. The pages of a PDF with four pages or more
are shared out the same way. A helper takes 105 to 310 MB while the read
runs, more on a larger image. The setting has three values, and none of them
changes the text or what is redacted:

| Value | Helpers |
|---|---|
| `automatic` (default) | One. For a PDF of five pages or more two, on a Mac with 16 GB of memory and eight cores or more. None on a Mac with under 8 GB of memory or three cores, or while macOS reports critical memory pressure. |
| `low-memory` | None. |
| `fastest` | One for every three bands, up to one per three cores, whatever the memory. For a PDF, two, or one for every four pages of a long one, with the same limit. Faster than `automatic` only on a very tall image or a long PDF. |

Set it for one run:

```bash
CHEAPSHOT_SPEED=low-memory cheapturn shot.png
```

To set it for every run, the plugins' included, put this in
`~/Library/Application Support/cheapshot/settings.json` (or in `$CHEAPSHOT_HOME`).
The variable wins over the file:

```json
{"speed": "low-memory"}
```

Any other value prints one warning line on stderr and counts as `automatic`.

## PDF

`--pages <N|N-M>` limits a PDF to one page or a range. The default is all
pages.

`--force-ocr` OCRs every PDF page and ignores its text layer. Without it, a
page keeps its text layer only when the layer agrees with an OCR of the page.
See [PDF](/pdf/).

## Video

`--scene <f>` is the scene-change threshold that decides when a new frame is
worth reading, default `0.25`. `--max-frames <n>` caps how many frames a
recording contributes, default `200`. `--dedupe <f>` drops a screen that is at
least this similar to the one before it, default `0.90`. `--frames-at` and
`--chapters` read the times you choose; see
[Video](/video/#cut-free-screens).

## Ledger

`--ledger` prints the cumulative savings across every run. `--no-ledger` runs
without recording this one. The [Ledger page](/ledger/) has the rest of
its options. `--version` prints the version and exits.
