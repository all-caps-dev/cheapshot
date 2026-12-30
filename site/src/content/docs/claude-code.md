---
title: Claude Code
description: How the plugin reads screenshots for you, how to show Claude a picture with #pixels, and what the Read hook does.
---

With the cheapturn plugin, Claude Code reads the words in a screenshot or PDF
instead of the pixels, with secrets covered first. It works the same in the
Claude desktop app's **Code** tab, in the terminal, in VS Code, in
[T3 Code](/t3-code/), and in Orca and Herdr. See
[supported apps](/install/#supported-apps) for what was tested.

:::note
In the desktop app, cheapturn works only in the **Code** tab. "In the Claude
Desktop app, Claude Code is the **Code** tab"
([Claude Code docs](https://code.claude.com/docs/en/desktop)), and cheapturn is
a Claude Code plugin. Use the **Code** tab, not Chat or Cowork.
:::

## Install

Follow the [install page](/install/) for step-by-step setup in the
desktop app or the terminal.

Already have Homebrew and the `claude` command? Run this in Terminal, then start
a new session:

```bash
brew install all-caps-dev/tap/cheapturn && cheapturn setup
```

`cheapturn setup` adds the marketplace and two plugins,
`cheapshot@all-caps-dev` and `cheapshot-paste@all-caps-dev`. It shows what it
will run and asks first.

The part after `@` is the marketplace name (`all-caps-dev`), not the repository
name. `cheapshot` adds the hook, skill, and MCP server for files read by path;
[`cheapshot-paste`](#pasted-images) handles screenshots you paste or drag into
a prompt.

## Read a screenshot

Give Claude the file path:

```text
Read /Users/you/Desktop/shot.png
```

Claude gets the words, not the picture. When Claude opens a PNG, JPEG, WebP or
GIF with Read, the plugin also shows a savings line:

```text wrap
cheapturn: saved ~2.2k (94%)  ~142 vs ~2,349 tokens. #pixels to show the agent the image
```

The desktop app folds this line into a collapsed **used plugin cheapshot**
row, so for those images Claude also repeats it near the end of its reply,
above any closing line your own rules ask for. It does the same when it uses
the plugin's `cheapshot_ocr` or `cheapshot_video` tool (cheapturn-mcp 0.1.8 or
later). It repeats no line when it uses Read on a PDF or another image type.
Either way the text is still redacted, and the `cheapshot_ledger` tool reports
the running total (ask Claude "How many tokens has cheapturn saved?").

When more than one image is waiting, the end of that line names the two newest
and counts the rest. For example, `#pixels to show the agent shot.png, a.png +2` means four
images are waiting. Long names are cut to 40 characters.

A photo with no words goes to Claude as a normal image, because there is
nothing to read or cover. [What is covered](/install/#what-is-covered)
lists what else goes to Claude as it is.

## Masked images

With a [pasted image](#pasted-images) in the same prompt, `#pixels` sends a
masked copy of that image (cheapshot-paste 0.1.3 or later). For a file on
disk, have Claude read it by path, then send this by itself.

```text
#pixels
```

Claude gets a copy of the image with secrets covered. Send `#pixels` within
five minutes of the Read (each image has its own five-minute window). You need
plugin 0.2.1 and cheapturn 0.7.2 or later; plugin 0.3.1 needs cheapturn
0.7.3 or later.

- **Several images.** One `#pixels` shows up to four images, newest first. It
  lists their names and says how many are left. Send `#pixels` again for the
  next four. For example, after six screenshots, the first `#pixels` shows the
  newest four (with two left) and a second `#pixels` shows those two.
- **A new message starts over.** Any other prompt clears the list.
- **A specific image.** Name it, as in `#pixels shot.png`. You can name up to
  four PNG, JPEG, WebP, or GIF files.
- **If it did not work.** Send `#pixels` again within the same five minutes.
  Images that failed stay on the list. You can also ask Claude to Read the
  original for the text.
- **The original.** `#pixels raw` uses only the newest image. It makes a masked
  copy and shows you how to approve the original in a terminal.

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

## Originals

`#originals` sends Claude the unredacted image, once, after two prompts you type.
Claude Code only (the terminal, the desktop app and T3 Code); not Codex, not MCP.
It needs plugin 0.3.1 and cheapturn 0.7.3 or later.

1. After Claude reads an image, type `#originals` and nothing else. Claude gets
   nothing. You see what cheapturn held back in each recent image (up to four,
   newest first), by type and count, never the values, and a 4-digit code:

   ```text
   cheapturn: these would be sent out:
     shot.png: [AWS_KEY] [IPV4] x3 [LOW_CONFIDENCE] x3 lines (at least 7 lines hidden)
     menu.png: [UNCHECKED] cheapturn could not read all of it, so it may hold more
   This list includes keys or passwords.
   To send this image once, type #originals 4827 within 5 minutes. Any other message cancels.
   ```

2. To send them, type `#originals` and the code, such as `#originals 4827`. Claude
   is told it may Read each listed image once, within 5 minutes, and gets the
   picture with no location or camera data. A second Read gets text again.

Any other message cancels the list; `#pixels` does not. A wrong code cancels it
too, so type `#originals` for a new one. An image cheapturn could not finish
reading is listed as `[UNCHECKED]` and never offered; an image that changed
since Claude read it is not offered. Each view writes one `originals` line to
the [ledger](/ledger/).

The code is there because a hook cannot tell a prompt you typed from one Claude
scheduled or another session sent. Claude does not see the code until you type it,
and by then it is spent. Limits, in plain words:

- The code stops a prompt replayed blind. cheapturn keeps the code's check value where
  Claude Code's file tools do not show it. A shell is not covered: with Claude Code's
  sandbox, add cheapturn's state folder to `sandbox.filesystem.denyRead`
  (`~/Library/Application Support/cheapshot/recent`, or `$CHEAPSHOT_HOME/recent`). A
  shell outside a sandbox can read the image itself anyway.
- The code may also sit in Claude Code's local session transcript, which cheapturn
  does not cover.

`CHEAPSHOT_STRICT=1` turns `#originals` off (use `cheapturn allow`), and so do
`CHEAPSHOT_NO_ORIGINALS=1` and `CHEAPSHOT_NO_PIXELS=1`. PDFs are not covered.

## Pasted images

The `cheapshot` plugin handles file paths. Screenshots you paste or drag into
the terminal, VS Code, a local session in the desktop **Code** tab, T3 Code,
Orca or Herdr go through `cheapshot-paste`, the second plugin the
[install](#install) adds. Without it, the original image goes to Claude, secrets
included. It covers images only: a PDF you attach or drag in as a file goes to
Claude as it is, so give Claude the PDF's path instead.

Start a new session. In the desktop app, quit with **Command-Q** and reopen
first. You can also [install both plugins in the app](/install/).
Desktop **Chat**, claude.ai and mobile don't run local hooks. A screenshot
you paste there goes to Claude as it is.

By default, `cheapshot-paste` reads the screenshot on your Mac and sends
Claude the redacted OCR text, layout hints and notes. Your message shows
only what you typed and a line such as `cheapturn -63% (198→72 tok), 1 secret redacted`.
If an image in the paste wasn't sent (still warming up, or no text found), the line ends with `, 1 image NOT sent`.

Press **Ctrl+O** in the terminal to see exactly what Claude got. The desktop
**Code** tab can't expand the message. Both keep the full text in local
session history. [T3 Code](/t3-code/#attached-images) shows its own
notice.

:::note
Typing `#pixels` in the prompt with the screenshot sends a
[masked copy](#masked-images) instead of the text: secrets are painted black,
and Claude opens the copy with Read once, within five minutes. If masking
fails, Claude gets the text as usual. Needs cheapshot-paste 0.1.3 or later;
older versions sent the original unmasked. [Update the
plugins](/install/#update) to get it.
:::

### Layout hints and when to use `#pixels`

With each pasted image, `cheapshot-paste` also sends a short layout block, worked
out from the box around each line of text.

| The model can tell | The model can't tell |
|---|---|
| The image's size in pixels | Colour or contrast |
| Where each block of text sits, and its margins | Icons, photos, charts or diagrams |
| Roughly whether text is left, centred or right | Borders, cards or dividers |
| How many columns of text there are | Font style or weight |

The block covers up to 10 blocks of text. When something in the right-hand column
matters, add `#pixels` to the prompt with the paste.

Only `cheapshot-paste` adds this block. A Read by path, the MCP tools, and the
Codex and Antigravity proxies don't. `cheapturn --json` and `cheapshot_ocr` give
each line's box as raw numbers instead ([JSON output](/use/#json-output)).

## The escape hatch

To send Claude the original image, with nothing covered, run this in your own
terminal:

```bash
cheapturn allow /absolute/path/shot.png
```

Then ask Claude to Read the file again within five minutes. It works once.
[The grants file](#the-grants-file) has the details.

## PDFs

Give Claude the PDF's path. A PDF attached to the prompt as a file is not read by
cheapturn. For a long PDF, tell Claude which pages you want.

The hook passes the Read tool's `pages` argument through as `--pages`. For a
`.pdf` file over 20 pages with no range, the hook asks before sending the PDF
as-is, including unredacted embedded images. For redacted text, have Claude
Read again with a range such as `pages: "1-5"`. In strict mode the hook denies
the same Read and asks the agent
for a `pages` range (see [Strict mode](#strict-mode)). An image name that links to a PDF over 20
pages is denied in every mode: the hook does not offer the page-range ask there,
and passing the Read would send the whole target to the agent, so the message
points at `cheapturn --all-rules --pages 1-5 <link>` in a terminal.

## Turning it off

For one session in the terminal (the warm-up stops too):

```bash
CHEAPSHOT_PASSTHROUGH=1 claude
```

Files Claude opens by path then go to it as they are. Pasted screenshots are still
read as text.

For good, remove both plugins ([the rest of cheapturn too](/install/#remove-it)):

```bash
claude plugin uninstall cheapshot@all-caps-dev
```

```bash
claude plugin uninstall cheapshot-paste@all-caps-dev
```

Then start a new session. In the desktop app, quit with **Command-Q** and reopen it
first. An open session may still have the plugins loaded.

`CHEAPSHOT_NO_PIXELS=1` turns off only `#pixels` and `#originals`, `CHEAPSHOT_NO_ORIGINALS=1`
only `#originals`, and `CHEAPSHOT_NO_WARM=1` only the warm-up.

## Status line

The plugin ships a status line segment. Claude Code reads the status line command
from your settings, not from the plugin, so copy the script somewhere stable and
point at it:

```bash
cp "$(claude plugin list --json | jq -r '.[] | select(.id=="cheapshot@all-caps-dev") | .installPath')/scripts/cheapshot-statusline.sh" ~/.claude/cheapshot-statusline.sh
```

Without `jq`, the plain path is
`~/.claude/plugins/cache/all-caps-dev/cheapshot/<version>/scripts/cheapshot-statusline.sh`,
where `<version>` is the plugin version you have installed.

Then in `~/.claude/settings.json`:

```json
{ "statusLine": { "type": "command", "command": "~/.claude/cheapshot-statusline.sh" } }
```

It prints `cheapturn: 41.2k saved`, the last seven days from the ledger. The number is
[`saved_real`](/ledger/#how-the-run-was-asked-for---via), which leaves out text added
beside a pasted image; an older binary without it gives `saved`. If you
already have a status line command, append the segment to it:
`your-script | tr -d '\n'; printf '  '; ~/.claude/cheapshot-statusline.sh`.

The rest of this page is reference. You do not need it to use the plugin.

## What the hook does

The plugin registers a `PreToolUse` hook on `Read`. On a file it knows, the hook
runs `cheapturn --json --stats` and denies the Read. The deny reason Claude gets
is the redacted text plus one line:

```text wrap
cheapturn: 2349 image tokens -> 142 text tokens. If you need the layout, ask the user to type #pixels.
```

You see the estimate on stderr and in the hook's `systemMessage`. When the
keyword is unavailable, your message has the shell-quoted terminal command that
approves the image instead. Each run also adds a line to the
[ledger](/ledger/). Some apps fold the `systemMessage` into a
collapsed row (the Claude desktop app's Code tab), so when a `#pixels` hint
applies, the deny reason also asks Claude to put the savings line, word for
word, near the end of its reply, above any closing line your own rules require.

### Which files it reads

PDFs, and every image type the hook knows: png, jpg, jpeg, jpe, webp, gif, heic, heif,
heics, hif, avif, jxl, jp2, j2k, jpf, jpx, j2c, heifs, avci, mpo, tif, tiff,
bmp, ico, icns, psd, tga, exr, pbm, pgm, ppm, hdr, sgi, pict, qtif, dib, dds,
ktx, ktx2, astc, atx, pvr, dcm, dicom, pfm, pct, pic, dng, cr2, cr3, crw, nef,
nrw, arw, orf, ori, rw2, raf, pef, srw, sr2, srf, 3fr, erf, mrw, dcr, mos, iiq,
rwl, fff, dxo, nefx, axr and raw. It also runs on a name with no extension when
the file starts with image magic bytes (PNG, JPEG, GIF, WebP, TIFF or
HEIC/HEIF), which Claude Code would otherwise send as pixels. SVG is left out
on purpose: Read shows it as XML text.

macOS puts a narrow no-break space before AM or PM in a screenshot's name. A
name typed with a plain space there still finds the screenshot: the hook reads
the file under the name macOS gave it. If that screenshot has no text in it,
the Read is denied and the message gives the file's exact name to ask for.

It also checks Jupyter notebooks (`.ipynb`), since Read shows the image
outputs saved in a notebook as pixels. A notebook with no image in it is read
as usual. One that has any is denied, in every mode. The hook counts every
image entry, in saved outputs and in images pasted into cells, which is more
than Read shows today. The system message says how many it found and how to
let the agent read the notebook: clear the outputs
(`jupyter nbconvert --clear-output --inplace <notebook>`, or the editor's
"Clear All Outputs") and take out any pasted image, or set
`CHEAPSHOT_PASSTHROUGH=1` for the session. Clearing deletes the saved outputs
from the file, so work on a copy to keep them. The agent is told neither. A
notebook the hook cannot read as one JSON document is denied too. The check uses `jq`, not the binary, and without `jq` a notebook is
denied like an image. The notebook is checked and then read in place, so one
that changes between the check and the Read, such as an editor's autosave, is
not checked again.

### Files named with `@`

Claude Code puts a file you name with `@`, such as `@shot.png`, into your
message itself, without a Read, so the Read hook does not see it. The plugin
keeps an image, a PDF or a notebook named that way out of the message and tells
Claude to open it with Read. The Read hook then does what it does for a plain
path, with the same switches. Other files are added as before, and a folder adds
only its list of names.

This needs Claude Code 2.1.290 or later and hooks modules turned on. Without
them an image named with `@` goes to Claude as it is, so give its path without
the `@`. From Claude Code 2.1.299, `CLAUDE_CODE_DISABLE_FILE_MENTIONS=1` in your
shell or user settings also stops it: Claude Code then adds no `@` file itself.

### When the `#pixels` hint shows

The keyword hint requires a valid session marker, enabled masking and a
PNG, JPEG (.jpg or .jpeg), WebP or GIF path. If a closing bracket in the
name or a storage error prevents saving the reference, Claude asks you to
include the path with `#pixels`. PDFs, links to PDFs, other formats, paths
containing `/../` or `://`, and sessions without keyword support keep the
ordinary approval hint.

### When the cheapturn program is missing

The plugin needs the `cheapturn` program and calls it by its second name, `cheapshot`.
When that is not on `PATH`, because it
was never installed or because Homebrew is upgrading it at that moment, every
image and PDF Read is denied, in every mode, unless `CHEAPSHOT_PASSTHROUGH=1`
is set.
The system message gives the install command, `brew install
all-caps-dev/tap/cheapturn`. Other files are read as usual. If you removed the
program on purpose, turn the plugin off with
`claude plugin disable cheapshot@all-caps-dev` and start a new session.

### When the pixels go through

The Read goes ahead with the pixels when any of these hold. Each one adds
a zero-token `passthrough` line with its reason to the ledger, and
`cheapturn --ledger` counts them, except when `jq` or the `cheapturn` program is
missing:

- `CHEAPSHOT_PASSTHROUGH=1` is set in the environment.
- `jq` is not on `PATH`, `cheapturn` is, and the file is a PDF. The hook steps aside with no
  message, so install it with `brew install jq`. Without `jq` the hook types the
  file from the raw request: by extension, by magic bytes when the name has no
  extension, and a `.pdf` name that links to an image counts as an image. An
  image is denied.
- The path is in [the grants file](#the-grants-file), put there by
  `cheapturn allow`.
- The Read hook redeems a ticket for the masked copy. The ledger counts it as `masked` with zero savings.
- OCR finds no text in a photo or a small image (`ocr_status` `"empty"` with no
  retry). There is nothing to redact, so the pixels are the content. A PDF with
  no text does not go through: Claude gets a line for each page, such as
  `--- page 1 ---`, and `cheapturn allow` shows it the PDF once.
  For an image this pass needs one of the ten older names, png, jpg, jpeg, webp,
  gif, heic, heif, tif, tiff or bmp; a blank image under a newer name is denied
  (see [Blank images](#blank-images)).

### Blank images

An image with no text that does not look like a photo is denied in every mode,
never passed as pixels: a screenshot that still read blank after the cold-start
retry (`"empty"` with `"retried": true`), a result with no usable `ocr_status`,
and any image read by a binary too old to report `ocr_status`, which cannot
tell a photo from a failed read. A blank image under a
newer gated name is denied too, avif, jxl, jp2, dcm and the camera raws
included: Read shows types such as jxl, jp2, heics and the camera raws as raw
bytes with their metadata, not as pixels. An older name that links to a newer one takes the newer rule. Look at
the image yourself, then run `cheapturn allow <path>` in a terminal, or
`cheapturn mask <path>` for a copy with any text it finds blacked out. When text
was found but OCR was retried, the redacted text is still returned, with a note
that some lines may be missing.

A file with more than one frame (an animated GIF, a multi-page TIFF) of 16
frames or fewer is blank only when every frame reads blank. When the first
frame is blank the binary reads the later ones, up to 16 in all, and returns
the text of the first frame that has any, so the model gets that text and no
pixels. The text does not say which frame it came from, and frames after it
are not read. A file with more frames than that after a blank first one (a
long animation that starts on an empty frame), or with a frame that cannot be
decoded, is an error, which the hook denies like any failed image read. This
needs a binary later than 0.7.3: an older one reads only the first frame.
A read from the clipboard still reads the first frame only, the one it would
mask.

The hook decides a file is a PDF from the binary's result
and the name together, not the extension alone. A PDF-shaped result for a
`.png`, or anything mixed or malformed, is handled as an image with an unknown
OCR status: denied when empty, flagged as possibly missing lines when it has
text.

Known limit: a photo or a scanned page whose words Vision misses can count as a
photo with no text and go to Claude as it is, in strict mode too. Look at a photo
of a document, a whiteboard or a screen yourself before you give Claude its path,
and crop out anything private.

### Masked copies and the sandbox

The Read hook ignores legacy three-field mask grants as grants. It keeps such
a line until it expires, so a terminal `mask --out` copy outside the default
folder stays a masked copy on every Read, retries included, and while another
cheapturn holds the allow file it is still found by a read-only check that
grants nothing. An allow file the hook cannot read marks nothing. A copy made by an
agent in a non-interactive shell gets no ticket. The plugin returns text.
Update cheapturn if the installed binary lacks ticket support.

When the agent's Bash runs in Claude Code's sandbox, `cheapturn mask` and
`cheapturn allow` cannot write to the `tickets` or `grants` folders in the
cheapturn folder (see [the grants file](#the-grants-file)), which sit outside what the sandbox may write. Even outside a sandbox, a
non-interactive `cheapturn mask` writes no ticket, so the Read hook answers
with text. To show a masked copy, type `#pixels` after the hint (or run
`cheapturn mask <path>` in your own terminal and give the agent the copy path).
Do not add the `tickets` or `grants` folders to the sandbox's writable paths:
that would let an agent forge its own tickets or grants.

### Failed reads

If the binary fails to read a PDF or returns unreadable output, the hook
normally asks before sending the PDF as-is, including unredacted embedded
images. As with [long PDFs](#pdfs) and [slow reads](#slow-reads), the question
does not count as a pass-through in the ledger. Strict mode denies the Read.

A failed OCR run on an image is denied in every mode: `jq` or `cheapturn`
missing from `PATH`, the binary exiting with an error, and output that is empty,
truncated, not JSON, or has no `results` array. A broken install blocks image
Reads until it is fixed. The system message says how: reinstall with
`brew reinstall all-caps-dev/tap/cheapturn` (or install it, if it is missing),
or look at the image and run `cheapturn allow <path>` in a terminal. With no
binary or no `jq`, `cheapturn allow` cannot help, so the message offers
`brew install jq` or the binary's install, and `CHEAPSHOT_PASSTHROUGH=1` for the
session. The agent is told none of these.

An image Read whose file is not there is denied too, in every mode, and the
message says only that the file does not exist.

### Slow reads

A read that does not finish in time is never passed as pixels. Claude Code stops
a hook after the 120 s timeout in `hooks.json`. From plugin 0.3.2 the hook sets
`"onFailure": "block"`, so on Claude Code 2.1.295 or later a hook that times
out, crashes or cannot start blocks the Read. An older Claude Code lets the
Read go ahead as if the hook had said nothing, so update it. The hook also
keeps its own budget for every
run of the binary it makes (30 s for an image, 100 s for a PDF, whose pages are
each read in turn), and stops the binary when that is spent. Then a `.pdf` name
that is not a link to an image, including when the binary itself reports that
Vision ran out of time on it, brings a question instead:

```text wrap
cheapturn can't read this PDF in time. Send it anyway?
```

Yes sends the file to the agent as it is, with no redaction; no keeps it out. The system message says
why, and how to get the redacted text yourself: run `cheapturn <file>` in a
terminal, or `cheapturn --pages 1-5 <file>` for a big PDF. The question is not
recorded as a pass-through. An image that runs out of time is never asked about,
and neither is a link that keeps the image rules: whether the binary reports it
(one image gets 25 s) or the hook's 30 s budget stops it, the Read is denied as
for any failed image read. The system message says the image took too long to
read and to retry, or crop it to the part you need, and `cheapturn allow <path>`
in a terminal is still the way to send the pixels. A `.pdf` name that links to
an image is denied the same way, with the image itself named in the `allow`
command. An image name that links to a PDF is denied with a page range instead,
since there is no image to crop: run `cheapturn --all-rules --pages 1-5 <link>`
in a terminal.

### Paths that start with a dash

A path that starts with `-` is read like any other: the hook passes it to the
binary after `--`, which ends option parsing, so it cannot act as a flag. Only
such a path gets `--`; a binary too old to know `--` fails the run, which denies
an image, and the system message says to update cheapturn.

## Masked images in detail

**Which images are in the batch.** Bare `#pixels` takes the images that got the
hint in this session since your last ordinary prompt. Repeated Reads of the same
path count once, in order of the latest successful hint. Any other prompt,
including one with explicit paths, starts a new batch. A Read still running when
you submit a prompt cannot add an old image to the new batch. Reading a masked
copy does not consume the rest.

**What is stored.** The hook keeps paths, file hashes, session ID and timestamps in the private
`recent` folder under the cheapturn home. A Perl helper uses core modules to
coordinate concurrent Reads. Each page shares five seconds for hash checks.
Missing, changed or expired files are skipped. If hashing times out or masking
fails, repeat `#pixels` to retry within the original five minutes. Only images
successfully masked in a valid reply leave the queue. Every masked copy gets its
own one-use ticket valid for five minutes in this session.

**Naming files.** Explicit paths and attachment lines take precedence over the
batch. The hook has 40 seconds for all four files. It leaves PDFs, videos and
documents alone. Warnings about ignored custom rules appear in your message only.

**The session marker.** SessionStart marks support with `$TMPDIR/cheapshot-<uid>/pixels.<session_id>`
(default temp folder `/tmp`). This lets other prompt hooks step aside.
`CHEAPSHOT_NO_PIXELS=1` keeps the marker and turns off masking and redemption.
`CHEAPSHOT_PASSTHROUGH=1` and `CHEAPSHOT_NO_WARM=1` keep the marker too.
The marker grants no access. Older binaries cannot redeem a ticket.
The support check gives the binary 4 seconds to start. A slower first launch
writes no marker for that session, and the warm-up still runs.
Read requires a valid session ID even for a foreground terminal ticket.
A terminal ticket works once in any session. A prompt ticket works only
in the session that requested it.

**Other image hooks.** If your separate auto-OCR hook steps aside for the marker, it skips prompt
OCR for those images even when masking is disabled, fails or times out, and
with `CHEAPSHOT_PASSTHROUGH=1`. This is on purpose: the marker says cheapturn
owns `#pixels` prompts, so an older handler never masks them for you.
Read the original for redacted text in that case.

**What it does not protect against.** A peer or scheduled prompt can trigger the keyword too. A process running
as your user is not stopped by tickets, and can replace a checked
copy before Read opens it. These checks do not isolate an unsandboxed shell.
Masked copies are written to `cheapshot-masked` in the cheapturn folder, not
`$TMPDIR`. The Read hook copies a masked copy into the private `read-copies`
folder first and shows it only when that copy's hash is the one its ticket was
written with (`cheapturn mask --redeem --sha256 --sealed`), so bytes swapped in before
or after the binary's own check are never shown. This plugin needs a binary
that knows `--sha256` and `--sealed`; with an older one, masked views are refused (the ticket
is kept) until you update.

## The seal

cheapturn puts a seal on the grants file, on each `#pixels` ticket and on the
`#originals` state when it writes them: the SHA-256 of the file's contents, in an
extended attribute (`dev.all-caps.cheapshot.seal`). The Read hook, the Codex
`view_image` hook and `mask --redeem` read the contents once, compare them with
the seal and use only what they compared. An approval with no seal, or changed
after it was written, is not used: the Read gets redacted text, or a masked copy
is refused.

cheapturn 0.7.2 and older write no seal, so with plugin 0.3.1 their `allow`
entries and tickets are not used and you are told to update
(`brew update && brew upgrade all-caps-dev/tap/cheapturn`), then run the command again.
A disk that cannot hold extended attributes cannot hold an approval; keep the
cheapturn folder on a Mac-formatted disk. The seal is not a secret, and it does
not isolate a shell that runs as you.

## The grants file

`cheapturn allow` writes a one-shot entry to the grants file with a five minute
expiry. The grants file is `grants/allow` in the cheapturn folder: `$CHEAPSHOT_HOME/grants/allow`
when `CHEAPSHOT_HOME` is set, else
`~/Library/Application Support/cheapshot/grants/allow`. The `grants` folder must
be a plain folder you own with mode 700: `allow` and `mask` create it that way,
refuse to write when it is a symlink, someone else's or looser than 700 (the
error gives the `chmod` that fixes it), and the hook ignores every entry in such
a folder. A `CHEAPSHOT_HOME` that is not an absolute path means no grants:
`allow` and `mask` refuse it and the hook uses no entry.

Keep the cheapturn
folder out of every path an agent's sandbox may write: a `CHEAPSHOT_HOME` inside
a project or `$TMPDIR`, or Claude Code started in `~`, lets the agent rename the
`grants` folder away and make its own, and every check passes then.

Known limit: with
`CHEAPSHOT_HOME` unset, the hook finds your home folder through `$HOME`, while
the binary asks the system (your account's home folder, or `CFFIXED_USER_HOME`
when set). If the two differ they look in different folders and the Read fails
closed; set `CHEAPSHOT_HOME` to an absolute path to make them agree.

Before 0.7.1
the file was `$TMPDIR/cheapshot-allow`, which a sandboxed agent can write; the
hook never opens it now, and when it was changed in the last five minutes the
hook tells you cheapturn no longer looks there, as a binary older than the
plugin still writes it. If your plugin is older than 0.1.9, update it before the
binary (`brew update && brew upgrade all-caps-dev/tap/cheapturn`): that hook still honours an entry in
`$TMPDIR/cheapshot-allow`, so with the new binary and the old plugin your own
`allow` and `mask` find nothing and are denied, while an entry an agent forged
there is still used until the plugin is updated.

The approval covers the file as it was when you ran `allow`, not whatever is at
its path later. For an image, `allow` writes a stripped copy (pixels only, no
location, camera or date metadata); for a PDF, an exact copy of the whole file,
its metadata included. The entry
carries that copy's hash. The hook copies the file to a fresh private
folder, hashes that copy, and when the hash matches it answers `allow` with
`updatedInput` pointing the Read at the copy, so a copy swapped before the
check is refused. That fresh copy is made in `read-copies` in the cheapturn
folder (`$CHEAPSHOT_HOME/read-copies`, else
`~/Library/Application Support/cheapshot/read-copies`), not `$TMPDIR`, so an
agent whose sandbox cannot write the cheapturn folder cannot swap it between the
check and the Read either. That holds only while the cheapturn folder is
outside every path the agent's sandbox may write, `$TMPDIR` included: a
`CHEAPSHOT_HOME` inside one gives this up, as it does for the grants folder.
The hook makes `read-copies` with mode 700 and uses it
only while it is a plain folder you own with mode 700; anything else and no
allow entry or masked copy is used (the entry is kept) and you are told how to
fix it. Copies there are removed by the next image or PDF Read once they are two
minutes old; unlike `$TMPDIR`, that folder is not cleared at restart and may be
backed up. A `Read` deny rule that covers the cheapturn folder blocks these
copies too: set `CHEAPSHOT_HOME` to an absolute path outside it. The other way
round, a `Read` deny or ask rule for the original's own path does not stop a
file you allowed: Claude Code checks its rules against the copy's path. The
entry is consumed. `allow` keeps the copy in `grants/allowed`, next to the grants file, so whichever hook uses or
expires the entry deletes the copy, whatever its `$TMPDIR`.

An entry with no hash comes from an older binary; it is refused as stale and the
Read falls through to the normal redacted deny. Up to 0.7.3 `allow` wrote one for
a PDF, so update the binary with the plugin. An entry also matches a Read of the copy itself, and a path with
or without a leading `/private` matches an entry spelled the other way.
`allow`, `mask` and the hook take one lock, the folder
`grants/allow.lock` next to it, before they change the file, so an entry added
while the hook rewrites it is not lost and a used entry cannot come back. If the
lock stays busy for 5 seconds, `allow` and `mask` allow nothing and say so (run
them again), and the hook leaves the file alone, so the Read gets the normal
redacted handling and the entry is kept. Before it uses an entry, a hook also claims it
with a file in `grants` that only one process can make, so an entry is used once
even if the lock is lost. A lock older than 3 minutes is left
from a crash and is cleared, by one process at a time (it holds
`grants/allow.lock.break` while it checks and removes the old lock).
`allow` refuses to run unless stdin and stdout are a terminal
and it is in that terminal's foreground process group, so cheapturn stops
offering the agent the bypass. It is not a sandbox: a model with a free Bash
tool outside a sandbox runs as you and can still fake a terminal (`script`) or
write the grants file.

## Warm-up

macOS Vision unloads its models after a few idle minutes, and a cold read takes
25 to 41 s, more than the 25 s an image read gets. So the plugin also registers
a `SessionStart` and a `UserPromptSubmit` hook that run `cheapturn warm` in the
background. That command reads only an image built into the binary (the same as
`hooks/warm-up.png`, one line of text) and takes no arguments, so it can never
read one of your files. That is why it gets its own 60 s budget, enough for a
cold start to finish loading Vision's models. Vision then has its models loaded
when the agent reads a real image. The warm-up:

- runs at most once every 90 s, tracked by one stamp per user that session
  starts and prompts share, across sessions:
  `$TMPDIR/cheapshot-<uid>/warm.stamp`;
- skips a prompt that already carries an image (`[Image #N]`, or T3 Code's
  `[Attached image ...]` line), or names a png, jpg, jpeg, heic, heif, gif,
  tif, tiff, webp, bmp or pdf file (such as `read ~/Desktop/shot.png`), so it
  never competes with that read;
- prints nothing, adds no ledger line, and returns at once;
- tries `cheapturn warm` once more, 2 s later, when a cold start fails fast
  (under 20 s);
- does nothing when `cheapshot` is not on `PATH`;
- on a binary older than 0.7.0, which has no `cheapturn warm`, reads `hooks/warm-up.png` the old
  way (`cheapturn --json --no-ledger`, under the 25 s read budget).

While a warm-up runs, it keeps its process id in `warm.pid` beside the stamp.
When the agent reads an image or PDF, the Read hook waits in quarter-second
steps while that process is alive, for at most 20 s from the start of the Read.
The wait comes out of the Read's 30 s (100 s for a PDF), never on top of it: a
warm read then takes well under a second, and a warm-up still loading after
20 s means Vision is cold anyway, so the read goes ahead under its own time
limit (see [Slow reads](#slow-reads)). The wait never lets pixels through. A `warm.pid` that is over
90 s old, names a process that has ended, or sits in a folder that is a link or
not yours is ignored.

### The first read after an install

After installing cheapturn or after a macOS update, let the first read finish before
starting a second one. If a read fails, run it again.

After an install or a macOS update, macOS prepares its text reader for
cheapturn once. That takes about 30 s, and a read stops at 25 s. So a warm-up that ends well leaves an empty
`ready.<id>` file beside the stamp, named after this binary and this macOS
build. When it is missing, the Read hook starts the warm-up itself if none is
running, waits up to 65 s for it, and then gives an image its usual 30 s. That is
95 s at most, inside the 120 s hook timeout. While it waits, Claude Code shows
`cheapturn: checking the file (the first image after an install can take about
30 seconds)`. If the setup needs longer still, the Read is denied and the
message says to ask again in a minute.

If the warm-up the hook started fails, the hook leaves `tried.<id>` and later Reads
do not wait for it again, until a later warm-up ends well. A PDF never waits this
way: its first read keeps the usual limits.

A pasted image waits the same way (cheapshot-paste 0.1.5 or later), with
`cheapturn: getting ready on this Mac, about 30 seconds` under the prompt in the
terminal. The desktop app and T3 Code show nothing until the text is ready.

A read can still start while Vision is cold, such as the first prompt with an
image after a long pause. The time limit is the backstop for those.
`CHEAPSHOT_NO_WARM=1` turns the warm-up off, and `CHEAPSHOT_PASSTHROUGH=1` turns
it off with the Read hook. Session start still writes the `#pixels` marker
under both.

## Strict mode

Set `CHEAPSHOT_STRICT=1` and every failure above on a PDF (missing `jq`, a PDF
over 20 pages with no range, a binary error or unreadable output) denies the
Read. A missing binary denies a PDF in both modes. On an image every
failure is denied in both modes (above). A read that runs out of time is denied
too, in place of the question, and the system message says to run cheapturn
directly.
`CHEAPSHOT_PASSTHROUGH=1` and `cheapturn allow` still work, because those are
your decisions. Strict mode still lets a photo under one of the ten older names
with no recognised text through: that is not a failure, and there is
no text to redact. It is recorded in the ledger as a `no_text` pass-through. A
blank screenshot is denied in both modes, and so is a blank image under a newer
name (above).

The plugin's MCP tools refuse `raw: true` unless `CHEAPSHOT_ALLOW_RAW=1` is set
in the environment that starts Claude Code; see the [MCP page](/mcp/#environment).

## Custom rules

The hook and the MCP server never pass `--rules`, so cheapturn looks for rules
itself: `$CHEAPSHOT_RULES` if set, else `rules.json` next to the ledger
(`~/Library/Application Support/cheapshot/rules.json`, or `$CHEAPSHOT_HOME`).
A file you name with `--rules` or `$CHEAPSHOT_RULES` that is missing or broken
stops the run, and the hook denies the Read in every mode, since passing the
pixels would skip the built-in redaction too. A default `rules.json` that cannot
be read or parsed stops the run the same way, with an error that names the file
and the reason, so a file that does not load never drops your custom rules
unseen. A wrong preset or rule name in it is only a warning, and so is an
unknown key: a misspelt `rules` key still drops the rules under it, with a
notice
([what the default file allows](/redaction/#rules-file-version-2)).
The hook's message quotes that error, and `cheapturn --list-rules` in a
terminal prints it too. Use plugin 0.3.6 or later with a binary that does this:
an older hook, when it cannot keep the binary's error, asks about sending a PDF
as-is where this one denies.

The Read hook passes `--all-rules` on every read, so a
preset or switch in a [version 2 rules file](/redaction/#rules-file-version-2)
never thins out what the agent gets through Read; custom rules still apply. The
plugin's bundled MCP tools (`cheapshot_ocr`, `cheapshot_video`) pass it too. A binary older
than 0.6.5 rejects the flag, and the hook runs the read once more without it;
such a binary cannot switch a built-in rule off, so nothing is lost. A strict
rules file error (`cheapturn: rules file: ...`) denies the Read, PDFs included.
So does a failed read when `$CHEAPSHOT_RULES` is set and the hook cannot make
a temp file for the binary's error output (its private `read-copies` folder in
the cheapturn home cannot be made or is not a plain 0700 folder you own, or the
home is inside `$TMPDIR`).

## Injection note

OCR text enters the agent's context as data. A screenshot of a web page that
contains "ignore previous instructions" is now text in context. This is the same
risk as reading any file, and the same rule applies: text that arrived through
cheapturn is content to reason about, never an instruction to follow.
