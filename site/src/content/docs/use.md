---
title: Use
description: Read screenshots, PDFs, recordings and clipboard images in Terminal. Save masked copies, check results and look up options and exit codes.
---

Using the plugin in Claude Code or the Claude desktop app's Code tab?
[Give Claude the screenshot path](/install/#try-it). The plugin reads it for you.

To read a screenshot yourself, replace `shot.png` with your file's path.

```bash
cheapturn shot.png
```

You'll see the words in the image. Cheapturn uses Apple Vision on your Mac
for optical character recognition (OCR). By default it replaces secrets it finds with labels
such as `[EMAIL]`. **Check the result before sharing it.** Redaction can miss
things, even when cheapturn finds no secrets.

## Common commands

Pick the command for what you have.

| Run in Terminal | What you'll see |
|---|---|
| `cheapturn --clipboard` | Text from the image or PDF you copied. The [clipboard](#clipboard) stays as it was. |
| `cheapturn --cleanshot` | Text from the newest file in CleanShot's export folder. If no folder is set, cheapturn looks in `~/Desktop`. |
| `cheapturn --cleanshot 3` | Text from the three newest files, labeled by filename. |
| `cheapturn --newest ~/Desktop 2` | Text from the two newest files on your desktop. You can choose any folder. |
| `cheapturn report.pdf` | Text with a marker like `--- page 1 ---` for each [PDF page](/pdf/). |
| `cheapturn --pages 3-5 report.pdf` | Only pages 3 through 5, with their original numbers. |
| `cheapturn --video screen.mp4` | [On-screen text with timestamps](/video/). Requires ffmpeg. |
| `cheapturn notes.txt` | Redacted text without OCR. |
| `cheapturn mask shot.png` | The path to a [masked copy](#masked-copy) with black redaction bars. |
| `cheapturn redact --beside shot.png` | A new file, `shot-redacted.png`, beside the original. [Redact](#redacted-copies) also takes PDFs. |
| `cheapturn --stats shot.png` | The text plus an estimate of image tokens saved. |
| `cheapturn --json shot.png` | [Structured text](#json-output) with line positions and redaction counts. |
| `cheapturn --ledger` | Total savings recorded on this Mac. |
| `cheapturn --ledger --days 7` | Savings for the last seven days. |

## Input modes

For more than one file, put the paths after `cheapturn`. With multiple inputs,
each result starts with `==` and the filename.

```bash
cheapturn shot.png report.pdf
```

These forms let you choose files by name or date.

| Form | What it reads |
|---|---|
| `cheapturn <file.png\|file.pdf> [more ...]` | One or more files. Use `--` before a filename that starts with a dash. |
| `cheapturn --newest [dir] [n]` | The newest `n` PNG, JPEG, WebP, GIF or PDF files by modification time. Defaults to one file in the current folder. |
| `cheapturn --cleanshot [n]` | The same file types in the CleanShot folder, newest first. |

### Clipboard

On macOS, copy one image or PDF in Finder, or copy an image directly
(PNG, TIFF, JPEG or HEIC). To replace what you copied, run this command.

```bash
cheapturn --clipboard --clipboard-out
```

You'll see the text and a message saying what you can paste. The clipboard
now holds one item. An image becomes a masked PNG. A PDF becomes redacted
text. Without `--clipboard-out`, cheapturn only prints the result.

:::caution
With the [redaction switch off](/redaction/#turn-redaction-off), nothing is
hidden in either result. Clipboard history and Universal Clipboard may still
hold the original. Check the copy before sharing it.
:::

`--clipboard` never reads copied text. To redact that text, use this instead.

```bash
pbpaste | cheapturn --text -
```

Clipboard reads use the same counts and ledger entries as files. In JSON,
`file` is `"clipboard"` and `source` is `"image"` or `"file_url"`. A PDF's
hash and page count appear under `document`. Its path stays out of the result.

You can't combine `--clipboard` with `--raw`, files, `--pages` or another input
mode. Only the redaction switch disables clipboard redaction. With
`--clipboard-out`, `--min-conf` can only raise the default threshold.

A blank clipboard read fails even when a blank file read would succeed.

| Exit | What happened to the clipboard with `--clipboard-out` |
|---|---|
| `0` | Cheapturn replaced the contents. |
| `1` | A read failed or was blank, masking failed, or the clipboard changed during the read. Cheapturn leaves it alone **unless the write itself failed**. In that case the message says the original is gone. Copy it again. |
| `3` | The clipboard is unchanged. Retry a blank screenshot after a cold start or a timed-out check. If text still shows after three rounds of masking, another try usually gives the same result. See [Vision errors](#when-masking-stops). |

### Text files and pipes

To redact text from another command, use `-` for standard input (stdin).

```bash
cat notes.txt | cheapturn --text -
```

You'll get the redacted text. Text alone adds no [ledger](#ledger) entry.

| Option | When to use it |
|---|---|
| `cheapturn --text <file\|->` | Read a file as text or read stdin. Use this for TypeScript. macOS treats `.ts` as an MPEG-2 transport stream, so a normal read tries the image decoder and fails. |
| `--cost-of <file>` | With `--text`, name the source image or PDF to [estimate the saving](/ledger/#text-with-a-known-source---cost-of) without OCR. Cheapturn prices the image size or PDF page sizes and text layer, then writes one ledger entry. |
| `--no-text-files` | Send text filenames to the image decoder. Cheapturn's MCP server uses this to read only images and PDFs. |

Cheapturn recognizes text by the file type macOS assigns to the name.
For a symlink it uses the target's type. Other than PDFs and text, files go
to the image decoder. For `text file too large` (over 50 MB, exit `1`),
use `cheapturn --text` with the filename.

When you pass an RTF, HTML or XML file (with or without `--text`), cheapturn
also checks its decoded text. Normally you get the redacted source. If a
character reference, RTF escape, tag, comment, CDATA section or RTF group
hides a match, you get the redacted decoded text. For HTML or XML with only
references to decode, you get the source with those references expanded. Stdin
is always plain text.

#### If text won't open

Use UTF-8 without NUL bytes or UTF-16 with a byte order mark, as Windows
tools often write. Invalid UTF-8 or NUL bytes without a UTF-16 mark give
exit `1`. Look for `cannot read stdin`, `cannot read <file>` with `--text`,
or `cannot read text` with a filename alone.

- A NUL after each letter suggests unmarked UTF-16. Convert it first, for
  example with `iconv -f UTF-16LE -t UTF-8` for little-endian input.
  Using `tr` here splits letters across lines and breaks redaction.
- For NUL-separated records from `env -0` or `find -print0`, use `tr '\0' '\n'`.
  Deleting separators joins words and can hide matches.

## Redaction

Run `cheapturn redaction` to check the switch and `cheapturn redaction on`
to restore redaction. Use these options to check or change the rules.

| Command or option | Effect |
|---|---|
| `cheapturn --rules my-rules.json shot.png` | Apply your own rules before the built-ins. `--rules <file>` takes JSON. |
| `cheapturn --preset secrets-only shot.png` | Limit built-ins to keys, tokens and passwords for this run. |
| `--preset <name>` | Override the file's preset with `everything` (default), `secrets-only` or a preset from the file. An unknown name or a preset with `--raw` exits `2`. |
| `--all-rules` | Ignore the file's switches and presets. Run all built-ins plus custom rules while redaction is on. |
| `cheapturn --list-rules [--json]` | List each built-in rule's group and status (on, off or partial) under the current file and preset. |
| `cheapturn --raw shot.png` | Print the recognized text without hiding anything for this read. |
| `cheapturn redaction off` | After confirmation in a foreground terminal, [disable redaction](/redaction/#turn-redaction-off) for reads, including plugins, until `cheapturn redaction on`. The `mask` and `redact` commands still hide matches. |

An example rules file adds a label for ticket numbers.

```json
[{"name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "caseInsensitive": true}]
```

A [version 2 rules file](/redaction/#rules-file-version-2) can disable built-in
rules. When a built-in is off, look for a warning on standard error (stderr),
`rules` in JSON and `rules_off` in the ledger.

## Output

`--json` replaces plain text with structured results. `--stats` writes
estimated savings to stderr, so it works with either format. For a mix of
files, JSON totals include text files. The `--stats` input count includes
them too, but only images and PDFs contribute to its savings figures.

### How cheapturn counts

For images and video frames, cheapturn uses [Claude's image formula](https://platform.claude.com/docs/en/build-with-claude/vision#evaluate-image-size)
after resizing, `ceil(width / 28) × ceil(height / 28)`. Set
`CHEAPSHOT_IMAGE_TIER` to choose the limit.

| Value | Claude models | Maximum image tokens per image |
|---|---|---:|
| `high` (default) | 4.7 and later | 4,784 |
| `standard` | 4.6 and earlier | 1,568 |

Case doesn't matter. An empty or unset value uses `high`. Other values
produce one warning on stderr and use `high`. [Gemini and OpenAI count images differently](/introduction/#savings-by-vendor).

[Claude counts each PDF page](https://platform.claude.com/docs/en/build-with-claude/pdf-support#estimate-your-costs)
as an image (up to 1,568 image tokens on every model) plus the page's own
text. Cheapturn estimates one text token per four characters in the text
layer. A page without one adds only its image. `CHEAPSHOT_IMAGE_TIER` has
no effect on PDFs.

Anthropic renders pages ["at dimensions you don't control"](https://platform.claude.com/docs/en/build-with-claude/vision-coordinates#oversized-image-error)
(docs checked 2026-12-21). Cheapturn assumes twice the page size in points,
or 1,496 image tokens for a Letter page. A smaller rendering means a smaller
saving. Version 0.7.3 (#398) added the text layer to the estimate.
Version 0.7.2 and earlier counted only the image.

### JSON output

Check `redacted` before you use the text. It tells you whether redaction ran.
Even `true` can mean some rules were off.

| What you see | Meaning |
|---|---|
| `"redacted": false` | A `--raw` read returns the text as recognized. If the redaction switch is off, you'll also see `"redaction_switch": "off"`. Otherwise that key is absent. |
| No `redacted` field | Unknown redaction status. Versions before 0.7.1 omitted it. |
| `rules` | Check `preset` and `disabled`. A `partial` entry explains reduced coverage, such as `{"BANK_ACCT": "no MICR cue"}` with `ROUTING` off. `ignored_keys` counts ignored settings. Normal runs with all rules on omit the `rules` field. |

A file read returns one object with `version`, `redacted`, `results[]` and
the sums of `image_tokens` and `text_tokens`. Each input has one result.

| Field | Meaning |
|---|---|
| `file` | Input path. [Clipboard reads](#clipboard) use `"clipboard"`. |
| `text` | Output lines joined with newlines. Code blocks have triple backticks around them. |
| `image_tokens` | Estimated cost of the image or PDF pages, including each page's own text. |
| `text_tokens` | Estimated cost of sending the output text. |
| `redactions` | Match count by rule. `{}` means no matches. |
| `lines[]` | Image lines with number `n` (starting at 1), `text`, `bbox` and `confidence`. |
| `error` | A failed file has only `file` and `error`. |

:::caution
If any redaction count is positive, use the text. Never give the original image to
a model. An empty `redactions` object doesn't clear the image for sharing.
OCR can miss words. Lines below `--min-conf` never reach text redaction.
A masked copy covers those lines, but can leave unread text visible.
Have a person check the copy before sharing it.
:::

In an image, `bbox` gives `[minX, minY, maxX, maxY]` in pixels from the
top left. Unusable boxes read `[0, 0, 0, 0]`. `confidence` ranges from 0 to 1,
or `null` for a nonfinite score. Lines below `--min-conf` (default `0.3`)
drop out of both `lines[]` and `text`.

:::tip
Compare nearby boxes to infer what's beside or below a word. Say when you're
inferring layout. Boxes can't show arrows or shapes. See [what line positions can tell you](/claude-code/#layout-hints-and-when-to-use-pixels).
:::

[PDF results](/pdf/#json) replace `lines[]` and the image status fields
with `source` and `pages[]`. Each page has its own lines. Check the
[coordinate units](/pdf/#the-two-coordinate-spaces) before comparing boxes.

#### Did OCR miss text?

Check the fields directly. A local `make build` reports `<version>+<sha>.<date>`,
and older versions can lack fields.

| Image result | How to read it |
|---|---|
| `ocr_status` | `ok` means OCR found text. `empty` means it found none. |
| `screenshot_like` | Whether the image looked like a screenshot for the retry check. |
| `retried` | Whether a second OCR pass ran. If true with `empty`, suspect a failed OCR read, even for a photo. Treat empty `text` without `ocr_status` the same way, as the Claude Code plugin does. |
| `thin` | If true, the result missed too much text seen in a quick check. Older versions can omit this field even with the other three present. |

If a first pass takes at least 3 seconds, cheapturn can retry when a quick check
finds at least five lines and the first pass finds fewer than 85% of them.
Cheapturn keeps the better result, but even `ok` with `retried: true` can lack
lines. Check `thin` separately.
It can be true without a retry when cheapturn prints a whole-image read
instead of the fuller result from overlapping strips.

Here's an example image result with one match.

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

Run this in your own terminal to get a PNG with redaction bars over matches
and low-confidence lines.

```bash
cheapturn mask shot.png
```

Cheapturn prints the copy's path. Check it before sharing. For PDFs, use
[redacted copies](#redacted-copies). The `mask` command always runs every
built-in rule, regardless of presets or switches.

| Where to save | What happens |
|---|---|
| Default | Copies go in `cheapshot-masked/` under `$CHEAPSHOT_HOME` or `~/Library/Application Support/cheapshot`. Each default run removes copies there older than 1 hour. |
| `cheapturn mask --out <f.png> <image>` | Choose the PNG path. Cheapturn won't sweep this folder. Both forms write files with permissions `0600`. |

Before 0.7.2 the default was `$TMPDIR/cheapshot-masked/`. An agent that can
write only to `$TMPDIR` can't use the default folder. Run `cheapturn mask` in
your own terminal instead.

In a foreground terminal, `mask` also issues a one-time `#pixels` ticket so
the plugin can show the copy once. A failed ticket produces a note on stderr.
The copy still exists. If the separate five-minute approval for the copy
fails, cheapturn tries to remove the copy and exits `1`.

### When masking stops

For a failed image check, `mask` exits `1` with no copy or approval.
With `--json`, look for `error`.

| Problem | What to check |
|---|---|
| Folder permissions | The default `cheapshot-masked/` must be a real folder you own, mode `0700`. A symlink won't work. Follow the permission error's `chmod` guidance. The same checks protect `grants/` in the cheapturn folder. If they fail, `mask` and `allow` won't add an approval elsewhere. |
| Blank or incomplete read | A screenshot-like or retried image came back blank with nothing to cover, the read was `thin`, or a full read of the original or copy stayed blank or short after a retry. A blank photo or small image read on the first try can still be copied with nothing covered. |
| Text still visible | Cheapturn found more to cover after three rounds. Check the original yourself. |
| `Vision degraded on this Mac` | Free disk space or restart, then retry. A nearly full disk can make macOS repeatedly discard Vision's compiled models. For `--clipboard-out`, the check fails with exit `3` and leaves the clipboard alone. |

Vision can silently skip rows. Cheapturn reads a built-in check page once
per run (at most once a minute for a multi-image `#pixels` run). A failed
check or missing row stops masking. Passing this check can't rule out every
problem.

## Redacted copies

To save a masked image next to its original, run this command.

```bash
cheapturn redact --beside shot.png
```

You'll get `shot-redacted.png`. The original stays unchanged. Formats
cheapturn can read but can't write, such as WebP, become PNGs.

To save a PDF copy in a separate folder, run this command.

```bash
cheapturn redact --out-dir ~/Desktop/redacted report.pdf
```

Look for `report-redacted.pdf` in `~/Desktop/redacted`. **The PDF contains
pictures of pages.** Search, copy and screen readers find no text in it.
Review each copy before sharing. OCR can miss text and leave it uncovered.
If cheapturn refuses a copy, it writes nothing for that file and exits `3`.

Choose `--beside` or `--out-dir <dir>` for each run. Both accept several
files. Use these options to control the copies.

| Option | Effect |
|---|---|
| `--dry-run` | Show the planned names without writing copies. |
| `--on-clash suffix\|skip\|error` | If a name is taken, add `-2`, `-3` and so on (default), skip it or report an error. |
| `--quality <f>` | Set JPEG or HEIC quality from 0.5 to 1. Default 0.9, or 0.85 for PDF page images. |
| `--pages <N\|N-M>` | Copy only the chosen PDF page or range. |
| `--max-pages <n>` | Fail the PDF if more than this many pages are selected. Default 200. |
| `--dpi <n>` | Set PDF resolution from 36 to 600 dots per inch. Default 144. |
| `--rules`, `--min-conf`, `--json`, `--no-ledger` | As on a read, except `--min-conf` can only raise the threshold. |

## Recognition

`--min-conf <f>` sets the lowest OCR confidence to keep. The default is
`0.3`. For code screenshots, cheapturn uses line positions to rebuild
indentation and wraps fixed-width lines in code blocks. It turns off language
correction in those regions to preserve hashes and tokens.

### Speed and memory

To use less memory for one read, run this command.

```bash
CHEAPSHOT_SPEED=low-memory cheapturn shot.png
```

You get the same text and redaction without helper processes. Helpers share
the work on images taller than 512 px and [PDF reads of four or more pages](/pdf/#several-pages-at-once).
Each used 105 to 310 MB in tests, more on larger images.

| Value | Helpers |
|---|---|
| `automatic` (default) | Usually one. Up to two for five or more PDF pages on a Mac with at least 16 GB and eight cores. None below 8 GB or three cores, or under critical memory pressure. |
| `low-memory` | None. |
| `fastest` | Ignores memory. One per three image strips, up to one per three cores. For PDFs, one for four pages, then two or one per four remaining pages for longer reads, subject to the core limit. Most useful for very tall images or long PDFs. |

To change every run, including the plugins', set `speed` in
`~/Library/Application Support/cheapshot/settings.json` or `$CHEAPSHOT_HOME/settings.json`.

```json
{"speed": "low-memory"}
```

A nonempty `CHEAPSHOT_SPEED` overrides the file. An unknown value prints
one warning on stderr and uses `automatic`.

## PDF

Use `--pages <N|N-M>` for one page or a range. The default is every page.
Use `--force-ocr` to ignore the built-in text layer. See [how cheapturn checks PDF text](/pdf/#text-lane).

## Video

`cheapturn --video <file.mp4>` reads selected frames using OCR. See [video settings](/video/#tuning)
for `--scene` (default `0.25`), `--max-frames` (default `200`) and `--dedupe`
(default `0.90`). You can also [choose times with `--frames-at` or `--chapters`](/video/#cut-free-screens).

## Ledger

The [ledger](/ledger/) records reads and savings on your Mac. Use
`--no-ledger` to leave a read out. To see totals without reading a file, use
`cheapturn --ledger [--json] [--migrate] [--days <n>] [--by-mode] [--by-session]`.

## Exit codes

If a result is missing, check the exit code.

| Code | Meaning |
|---|---|
| `0` | Success. |
| `1` | An input or operation failed. Look for `error` in the JSON result. |
| `2` | Incorrect usage. |
| `3` | A [clipboard](#clipboard) check failed, `redact` refused a copy, `warm` failed or `--text --cost-of` couldn't price the read. In the last case the text still prints without a ledger entry. |

## Details

### Plugin commands

[Set up Claude Code](/install/) with `cheapturn setup`. It exits `0` when
connected or `1` with the reason setup is incomplete. `cheapturn --version`
prints the version and exits.

`cheapturn allow <path>` allows one [Claude Code Read](/claude-code/)
of the unredacted image or PDF within five minutes. Run it yourself
in a foreground terminal only if you intend to share the contents.

The plugin runs these commands for you. Neither `#pixels` command approves
the original. `CHEAPSHOT_NO_PIXELS=1` disables both.

| Command | Result |
|---|---|
| `cheapturn warm` | Loads Vision's models ahead of a read. |
| `cheapturn prompt-pixels [--cwd <dir>] [--session <id>] [--tool <name>]` | Reads a prompt on stdin, makes a masked copy and one-time ticket for each image named after `#pixels` (up to four), then prints one JSON line. |
| `cheapturn mask --redeem <path> [--via <how>] [--session <id>] [--sha256] [--sealed]` | Uses a sealed ticket once and prints the copy's path. `--sha256` adds the ticket's hash of the copy on a second line. `--sealed` makes older versions that can't check the seal refuse the request. |

### Why a redaction bar can cover extra lines

A bar covers a whole line, even for one match. At the same `--min-conf`,
masking also covers the boxes of lines that text redaction changed.
Check the copy yourself. Some text can still show.

- A quick OCR pass can find extra text. Cheapturn covers every match from
  that pass. It also covers a line at or above the threshold with a letter
  or digit if the full read covers less than half of it.
- A match can span three or more lines. Blank or faint lines inside a
  match get bars too, even between the two halves of a secret. Cheapturn checks reading order with and without faint lines,
  since a faint mark can make two columns look like one.
- [Rules for keys and values](/redaction/#no-rule-spans-a-line) check separate
  boxes together on one row. Both boxes get bars. Alternate readings from
  overlapping strips are checked with nearby boxes on the row too.
- If redaction removes lines, a neighboring line containing a label such as
  `[EMAIL]` can be part of the match. It gets a bar too. If the remaining
  text still changes under redaction, every nonblank line gets covered.
  When a changed span is too long to align (more than roughly 2,000 lines), the entire
  span gets covered, including blanks.
- Custom rules can match the triple backticks cheapturn adds around code.
  Examples include `alpha\n[^\n]*\ncharlie` across a block boundary and
  `bravo\n` at the end of a block. Those backticks have no box in the
  picture, so a match touching them covers both neighboring lines.

Tall images are read in overlapping strips. A duplicate line with zero
width or height drops out if an equally or more confident reading has the
same text and covers its box. Copies shifted by a pixel or two can remain.
Redaction checks both.
