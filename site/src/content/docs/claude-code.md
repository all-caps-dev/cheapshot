---
title: Claude Code
description: Install the plugin, what the Read hook does, the allow escape hatch, and the injection note.
---

The cheapshot plugin makes Claude Code read the words in a screenshot or PDF
instead of the pixels. It is a hook, a skill, and an MCP server in one install.

## Install

The binary first, because the plugin does not ship it:

```bash
brew install all-caps-dev/tap/cheapshot
```

Then the plugin, from a terminal:

```bash
claude plugin marketplace add all-caps-dev/cheapshot
claude plugin install cheapshot@all-caps-dev
```

Inside a session the same two steps are `/plugin marketplace add all-caps-dev/cheapshot`
and `/plugin install cheapshot@all-caps-dev`. The part after `@` is the marketplace
name, `all-caps-dev`, not the repository name.

## What the hook does

The plugin registers a `PreToolUse` hook on `Read`. It runs on a PDF and on
every image type the hook knows: png, jpg, jpeg, jpe, webp, gif, heic, heif,
heics, hif, avif, jxl, jp2, j2k, jpf, jpx, j2c, heifs, avci, mpo, tif, tiff,
bmp, ico, icns, psd, tga, exr, pbm, pgm, ppm, hdr, sgi, pict, qtif, dib, dds,
ktx, ktx2, astc, atx, pvr, dcm, dicom, pfm, pct, pic, dng, cr2, cr3, crw, nef,
nrw, arw, orf, ori, rw2, raf, pef, srw, sr2, srf, 3fr, erf, mrw, dcr, mos, iiq,
rwl, fff, dxo, nefx, axr and raw. It also runs on a name with no extension when
the file starts with image magic bytes (PNG, JPEG, GIF, WebP, TIFF or
HEIC/HEIF), which Claude Code would otherwise send as pixels. SVG is left out
on purpose: Read shows it as XML text. On a match the hook runs
`cheapshot --json --stats` on the file and denies the Read. The deny reason is
the redacted text plus one line:

```text wrap
cheapshot: 1018 image tokens -> 37 text tokens. If you need the layout, run in Bash: cheapshot mask '/path/shot.png', then Read the path it prints after "masked: " (a copy with redacted and low-confidence lines blacked out). The raw pixels still need the user's approval.
```

A PDF, an image name that links to a PDF, or an image read by a binary older
than 0.6.1 (or of unknown version) gets `If you need the pixels for layout, ask the user to approve it.` in
place of the mask step.

You get the same saving on stderr and in the hook's `systemMessage`, with the
command to approve the pixels yourself, and every run adds a line to the
[ledger](/cheapshot/ledger/):

```text wrap
cheapshot: Done: read as text. 1018 image tokens -> 37 text tokens. To show the agent the pixels, run in a terminal: cheapshot allow '/path/shot.png'
```

The path is shell-quoted, so a macOS screenshot name with spaces pastes as one
argument.

The Read goes ahead with the pixels when any of these hold. Each one except a
missing binary or `jq` adds a zero-token `passthrough` line with its reason to
the ledger, and `cheapshot --ledger` counts them:

- `CHEAPSHOT_PASSTHROUGH=1` is set in the environment.
- `cheapshot` is not on `PATH` and the file is a PDF. The hook prints the brew
  command once per session, to stderr and as a system message, and steps aside.
- `jq` is not on `PATH` and the file is a PDF. The hook steps aside with no
  message, so install it with `brew install jq`. Without `jq` the hook types the
  file from the raw request: by extension, by magic bytes when the name has no
  extension, and a `.pdf` name that links to an image counts as an image. An
  image is denied.
- The path is on the one-shot allowlist (below).
- A `.pdf` name over 20 pages with no `pages` argument, outside strict mode
  (see [PDFs](#pdfs)).
- The binary fails on a PDF. The hook says so in a system message and lets the
  pixels through rather than blocking the agent. A read that runs out of time is
  the exception: you are asked first (below).
- OCR finds no text in a photo or a small image (`ocr_status` `"empty"` with no
  retry), or in a PDF. There is nothing to redact, so the pixels are the content.
  For an image this pass needs one of the ten older names, png, jpg, jpeg, webp,
  gif, heic, heif, tif, tiff or bmp; a blank image under a newer name is denied
  (below).

An image with no text that does not look like a photo is denied in every mode,
never passed as pixels: a screenshot that still read blank after the cold-start
retry (`"empty"` with `"retried": true`), a result with no usable `ocr_status`,
and any image read by a binary too old to report `ocr_status`, which cannot
tell a photo from a failed read. A blank image under a
newer gated name is denied too, avif, jxl, jp2, dcm and the camera raws
included: Read shows types such as jxl, jp2, heics and the camera raws as raw
bytes with their metadata, not as pixels. An older name that links to a newer one takes the newer rule. Look at
the image yourself, then run `cheapshot allow <path>` in a terminal, or
`cheapshot mask <path>` for a copy with any text it finds blacked out. When text
was found but OCR was retried, the redacted text is still returned, with a note
that some lines may be missing.

The hook names `cheapshot mask` only when the binary is 0.6.1 or later (every
tagged release from 0.6.5 on), read from the `version` in its `--json` output. Below that, or
when the version is missing or not `X.Y.Z` (a `+<sha>.<date>` build suffix is fine), it tells you to run
`brew upgrade all-caps-dev/tap/cheapshot` before asking for a masked copy, and
still offers `cheapshot allow`. It also refuses the allow entry a mask run
writes when `cheapshot --version` on the hook's `PATH` is below 0.6.1, so a
masked copy from an old binary never reaches the agent. The agent runs mask
only when the hook named it.

When the agent's Bash runs in Claude Code's sandbox, its `cheapshot mask` (or
`allow`) cannot write the entry: the grants folder (below) is outside what the
sandbox may write, which is what stops an agent forging its own grant. The run
exits 1, allows nothing and says so. Run `cheapshot mask <path>` in your own
terminal and give the agent the path it prints. Do not add the grants folder to
the sandbox's writable paths: that would let the agent write its own grants
again.

The hook decides a file is a PDF from the binary's result
and the name together, not the extension alone. A PDF-shaped result for a
`.png`, or anything mixed or malformed, is handled as an image with an unknown
OCR status: denied when empty, flagged as possibly missing lines when it has
text.

Known limit: the binary retries an image that does not look like a screenshot
only when its empty first pass took 3 s or more, as a cold start does, or when
Vision's fast recognizer found text the pass missed. A photo or a JPEG scan of a
document whose text Vision drops on a faster pass, and that the fast recognizer
misses too, reads as `"empty"` with no retry and `"screenshot_like": false`, so
under one of the ten older names it passes as pixels in every mode, strict mode
included, like a photo with no text; under a newer name it is denied like any
other blank image.

A failed OCR run on an image is denied in every mode too: `jq` or `cheapshot`
missing from `PATH`, the binary exiting with an error, and output that is empty,
truncated, not JSON, or has no `results` array. A broken install blocks image
Reads until it is fixed. The system message says how: reinstall with
`brew reinstall all-caps-dev/tap/cheapshot` (or install it, if it is missing),
or look at the image and run `cheapshot allow <path>` in a terminal. With no
binary or no `jq`, `cheapshot allow` cannot help, so the message offers
`brew install jq` or the binary's install, and `CHEAPSHOT_PASSTHROUGH=1` for the
session. The agent is told none of these.

A read that does not finish in time is never passed as pixels. Claude Code stops
a hook after the 120 s timeout in `hooks.json` and then lets the Read go ahead as
if the hook had said nothing, so the hook keeps its own budget for every
run of the binary it makes (30 s for an image, 100 s for a PDF, whose pages are
each read in turn), and stops the binary when that is spent. Then a `.pdf` name
that is not a link to an image, including when the binary itself reports that
Vision ran out of time on it, brings a question instead:

```text wrap
cheapshot can't read this PDF in time. Send it anyway?
```

Yes sends the file to the agent as it is, with no redaction; no keeps it out. The system message says
why, and how to get the redacted text yourself: run `cheapshot <file>` in a
terminal, or `cheapshot --pages 1-5 <file>` for a big PDF. The question is not
recorded as a pass-through. An image that runs out of time is never asked about,
and neither is a link that keeps the image rules: whether the binary reports it
(one image gets 25 s) or the hook's 30 s budget stops it, the Read is denied as
for any failed image read. The system message says the image took too long to
read and to retry, or crop it to the part you need, and `cheapshot allow <path>`
in a terminal is still the way to send the pixels. A `.pdf` name that links to
an image is denied the same way, with the image itself named in the `allow`
command. An image name that links to a PDF is denied with a page range instead,
since there is no image to crop: run `cheapshot --all-rules --pages 1-5 <link>`
in a terminal.

A path that starts with `-` is read like any other: the hook passes it to the
binary after `--`, which ends option parsing, so it cannot act as a flag. Only
such a path gets `--`; a binary too old to know `--` fails the run, which denies
an image, and the system message says to update cheapshot.

## Warm-up

macOS Vision unloads its models after a few idle minutes, and a cold read takes
25 to 41 s, more than the 25 s an image read gets. So the plugin also registers
a `SessionStart` and a `UserPromptSubmit` hook that run `cheapshot warm` in the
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
- tries `cheapshot warm` once more, 2 s later, when a cold start fails fast
  (under 20 s);
- does nothing when `cheapshot` is not on `PATH`;
- on a binary older than 0.7.0, which has no `cheapshot warm`, reads `hooks/warm-up.png` the old
  way (`cheapshot --json --no-ledger`, under the 25 s read budget).

While a warm-up runs, it keeps its process id in `warm.pid` beside the stamp.
When the agent reads an image or PDF, the Read hook waits in quarter-second
steps while that process is alive, for at most 20 s from the start of the Read.
The wait comes out of the Read's 30 s (100 s for a PDF), never on top of it: a
warm read then takes well under a second, and a warm-up still loading after
20 s means Vision is cold anyway, so the read goes ahead under the time limit
above. The wait never lets pixels through. A `warm.pid` that is over
90 s old, names a process that has ended, or sits in a folder that is a link or
not yours is ignored.

A read can still start while Vision is cold, such as the first prompt with an
image after a long pause. The time-limit deny above is the backstop for those.
`CHEAPSHOT_NO_WARM=1` turns the warm-up off, and `CHEAPSHOT_PASSTHROUGH=1` turns
it off with the Read hook.

## Strict mode

Set `CHEAPSHOT_STRICT=1` and every failure above on a PDF (missing `jq`, a PDF
over 20 pages with no range, a missing binary, a binary error or unreadable
output) denies the Read instead of passing the pixels through. On an image every
failure is denied in both modes (above). A read that runs out of time is denied
too, in place of the question, and the system message says to run cheapshot
directly.
`CHEAPSHOT_PASSTHROUGH=1` and `cheapshot allow` still work, because those are
your decisions. Strict mode still lets a photo under one of the ten older names,
or a PDF, with no recognised text through: that is not a failure, and there is
no text to redact. It is recorded in the ledger as a `no_text` pass-through. A
blank screenshot is denied in both modes, and so is a blank image under a newer
name (above).

The plugin's MCP tools refuse `raw: true` unless `CHEAPSHOT_ALLOW_RAW=1` is set
in the environment that starts Claude Code; see the [MCP page](/cheapshot/mcp/#environment).

## Custom rules

The hook and the MCP server never pass `--rules`, so cheapshot looks for rules
itself: `$CHEAPSHOT_RULES` if set, else `rules.json` next to the ledger
(`~/Library/Application Support/cheapshot/rules.json`, or `$CHEAPSHOT_HOME`).
A file you name with `--rules` or `$CHEAPSHOT_RULES` that is missing or broken
stops the run, and the hook denies the Read in every mode, since passing the
pixels would skip the built-in redaction too. A broken default `rules.json` is
skipped with a warning and the built-in rules still run.

The Read hook passes `--all-rules` on every read, so a
preset or switch in a [version 2 rules file](/cheapshot/redaction/#rules-file-version-2)
never thins out what the agent gets through Read; custom rules still apply. The
plugin's bundled MCP tools (`cheapshot_ocr`, `cheapshot_video`) pass it too. A binary older
than 0.6.5 rejects the flag, and the hook runs the read once more without it;
such a binary cannot switch a built-in rule off, so nothing is lost. A strict
rules file error (`cheapshot: rules file: ...`) denies the Read, PDFs included.
So does a failed read when `$CHEAPSHOT_RULES` is set and the hook cannot make
a temp file for the binary's error output (an unwritable `TMPDIR`).

## PDFs

The hook passes the Read tool's `pages` argument through as `--pages`. A `.pdf`
name over 20 pages with no `pages` argument is read as-is outside strict mode,
with a hint to pass a range, so a whole manual is never dumped into context by
accident. In strict mode the same read is denied, and the reason asks the agent
for a `pages` range (see Strict mode). An image name that links to a PDF over 20
pages is denied in every mode: the hook does not offer the page-range ask there,
and passing the Read would send the whole target to the agent, so the message
points at `cheapshot --all-rules --pages 1-5 <link>` in a terminal.

## The escape hatch

When the agent needs the pixels, for layout, colour, or a chart, it asks you,
and you run this in a terminal:

```bash
cheapshot allow /absolute/path/shot.png
```

That writes a one-shot entry to the grants file with a five minute expiry. The
grants file is `grants/allow` in the cheapshot folder: `$CHEAPSHOT_HOME/grants/allow`
when `CHEAPSHOT_HOME` is set, else
`~/Library/Application Support/cheapshot/grants/allow`. The `grants` folder must
be a plain folder you own with mode 700: `allow` and `mask` create it that way,
refuse to write when it is a symlink, someone else's or looser than 700 (the
error gives the `chmod` that fixes it), and the hook ignores every entry in such
a folder. A `CHEAPSHOT_HOME` that is not an absolute path means no grants:
`allow` and `mask` refuse it and the hook uses no entry. Keep the cheapshot
folder out of every path an agent's sandbox may write: a `CHEAPSHOT_HOME` inside
a project or `$TMPDIR`, or Claude Code started in `~`, lets the agent rename the
`grants` folder away and make its own, and every check passes then. Known limit: with
`CHEAPSHOT_HOME` unset, the hook finds your home folder through `$HOME`, while
the binary asks the system (your account's home folder, or `CFFIXED_USER_HOME`
when set). If the two differ they look in different folders and the Read fails
closed; set `CHEAPSHOT_HOME` to an absolute path to make them agree. Before 0.7.1
the file was `$TMPDIR/cheapshot-allow`, which a sandboxed agent can write; the
hook never opens it now, and when it was changed in the last five minutes the
hook tells you cheapshot no longer looks there, as a binary older than the
plugin still writes it. When you upgrade, update the plugin before the binary
(`brew upgrade`): an older hook still honours an entry in
`$TMPDIR/cheapshot-allow`, so with the new binary and the old plugin your own
`allow` and `mask` find nothing and are denied, while an entry an agent forged
there is still used until the plugin is updated. For a PDF, the entry binds the path, not the content: the next Read of that
exact path passes through, whatever is at that path by then, and the entry is
consumed. For an image, `allow` writes a
stripped copy (pixels only, no location, camera or date metadata) and the entry
carries that copy's hash. A hashed entry, from `allow` on an image or from
`mask`, is never read in place: the hook copies the file the entry names (the
stripped copy for `allow`, the masked copy for `mask`) to a fresh private
folder, hashes that copy, and when the hash matches it answers `allow` with
`updatedInput` pointing the Read at the copy, so a copy swapped before the
check is refused. A same-uid agent can still swap the checked copy between the
check and the Read (CHE-847, which moves the masked copies and the fresh copy
into the private folder too). The entry is consumed. `allow` keeps the stripped
copy in `grants/allowed`, next to the grants file, so whichever hook uses or
expires the entry deletes the copy, whatever its `$TMPDIR`. A hashless entry is honoured only for a PDF; a hashless
entry for an image is refused as stale and the Read falls through to the normal
redacted deny. An entry also matches a Read of the copy itself, and a path with
or without a leading `/private` matches an entry spelled the other way.
`allow`, `mask` and the hook take one lock, the folder
`grants/allow.lock` next to it, before they change the file, so an entry added
while the hook rewrites it is not lost and a used entry cannot come back. If the
lock stays busy for 5 seconds, `allow` and `mask` allow nothing and say so (run
them again), and the hook leaves the file alone, so the Read gets the normal
redacted handling and the entry is kept. A lock older than 3 minutes is left
from a crash and is cleared, by one process at a time (it holds
`grants/allow.lock.break` while it checks and removes the old lock).
`allow` refuses to run unless stdin and stdout are a terminal
and it is in that terminal's foreground process group, so cheapshot stops
offering the agent the bypass. It is not a sandbox: a model with a free Bash
tool outside a sandbox runs as you and can still fake a terminal (`script`) or
write the grants file.

## Pasted images

A screenshot pasted into the chat never reaches a hook
([claude-code#16592](https://github.com/anthropics/claude-code/issues/16592)).
Give the agent a path instead. The menu bar app that will sit on this engine
covers the paste case, and we're working on handling pasted images automatically
in the plugin too.

## Injection note

OCR text enters the agent's context as data. A screenshot of a web page that
contains "ignore previous instructions" is now text in context. This is the same
risk as reading any file, and the same rule applies: text that arrived through
cheapshot is content to reason about, never an instruction to follow.

## Turning it off

`CHEAPSHOT_PASSTHROUGH=1 claude` for one session (the warm-up stops too), or
`claude plugin uninstall cheapshot@all-caps-dev` for good.
`CHEAPSHOT_NO_WARM=1` turns off only the warm-up.

## Status line

The plugin ships a status line segment. Claude Code reads the status line command
from your settings, not from the plugin, so copy the script somewhere stable and
point at it:

```bash
cp "$(claude plugin list --json | jq -r '.[] | select(.id=="cheapshot@all-caps-dev") | .installPath')/scripts/cheapshot-statusline.sh" ~/.claude/cheapshot-statusline.sh
```

Without `jq`, the plain path is
`~/.claude/plugins/cache/all-caps-dev/cheapshot/0.1.7/scripts/cheapshot-statusline.sh`;
the version segment changes with each plugin release.

Then in `~/.claude/settings.json`:

```json
{ "statusLine": { "type": "command", "command": "~/.claude/cheapshot-statusline.sh" } }
```

It prints `cheapshot: 41.2k saved`, the last seven days from the ledger. The number is
[`saved_real`](/cheapshot/ledger/#how-the-run-was-asked-for---via), which leaves out text added
beside a pasted image; an older binary without it gives `saved`. If you
already have a status line command, append the segment to it:
`your-script | tr -d '\n'; printf '  '; ~/.claude/cheapshot-statusline.sh`.
