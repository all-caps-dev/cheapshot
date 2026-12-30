# cheapshot-paste

A Claude Code plugin for pasted images. When you paste a screenshot into a prompt, the model gets cheapturn's text instead of the image's pixels. cheapturn reads the image on your Mac with Apple's Vision OCR and redacts secrets before the text reaches the model, so a screenshot of a terminal, a settings pane or an error dialog costs text tokens, not image tokens, and a key its rules catch is replaced with a label before that text leaves your Mac.

> **Beta.** Redaction is best-effort: an OCR misread or an unfamiliar format can leave a secret unmasked. Read "Limits and residual risk" before you rely on it.

It covers images only. A PDF attached to a prompt as a file goes to the model as it is; give Claude the PDF's path instead, which the `cheapshot` plugin reads.

It is a hooks module (a plugin whose `hooks/hooks.json` names a TypeScript module). A plain `UserPromptSubmit` hook cannot remove a pasted image, only add text beside it, so without this plugin a paste reaches the model as pixels, unredacted.

## Who it is for: screenshots of words, not layout

Use it when the words in a screenshot are what the model needs: terminal output, error dialogs, settings panes, docs, dashboards, tickets, chat. The model gets the words at a fraction of the tokens, with secrets redacted.

It is not for visual work on its own. From text alone the model cannot see colour, spacing, icons, charts or how a design looks. One thing helps: every paste carries a short layout block worked out from the OCR line boxes (margins, offset from centre, an alignment guess, columns). When the look is the question, add `#pixels` to that prompt and the model gets a masked copy of the image (secrets painted black) instead of the text.

## Requirements

| Need | Why |
| --- | --- |
| macOS 13 or newer | Vision OCR runs on the Mac |
| The cheapturn binary, 0.7.1 or newer (0.8.0 or newer, with the `cheapshot` plugin 0.3.10, for `#pixels`): `brew install all-caps-dev/tap/cheapturn` | does the OCR and the redaction, and says in its output that it redacted. An older binary does not say so, and every paste is held back. The plugin looks for its second name, `cheapshot`, in `/opt/homebrew/bin` and `/usr/local/bin`, then with `which cheapshot`. Without it every paste is held back. |
| A Claude Code build that runs hooks modules | hand-tested on Claude Code 2.1.346 and 2.1.353 |
| The `cheapshot` plugin from this same marketplace (recommended) | its Read hook redacts a Read of T3's saved file, which the model could still try on its own. Without it, nothing stops such a Read: use level 02 or 04 (see "Levels"). |

## Install

At the prompt of a terminal Claude Code session:

```
/plugin install cheapshot-paste --marketplace all-caps-dev/cheapturn
```

Answer `y` to add the marketplace, then pick a scope (user scope loads it in every session). From a shell:

```
claude plugin install cheapshot-paste --marketplace all-caps-dev/cheapturn
```

Install the `cheapshot` plugin beside it the same way (`cheapshot` in place of `cheapshot-paste`), or see the [main README](../README.md#install-quickstart-for-claude-code-and-claude-desktop).

In the Claude desktop app, where `/plugin` does not run: click **+** next to the prompt box, then **Plugins**, **Add marketplace** with `all-caps-dev/cheapturn`, then **Add plugin** and pick **cheapturn paste** (its id is `cheapshot-paste`).

To try it for one session with nothing installed, from a clone of this repository:

```
claude --plugin-dir paste-plugin
```

Paste a screenshot with some text in it and ask: "Did you get an image block or text? Quote what it says." In the terminal and the desktop Code tab, your message should show just your question and one line under it with the tokens saved and the secrets redacted, such as `cheapturn -63% (198→72 tok), 1 secret redacted`. The model should say it got text and quote the OCR. By default, its reply also repeats the tokens saved.

## Where it works

Tested on macOS on 2026-12-20 and 2026-12-21 with `cheapshot-paste` 0.1.3: paste, drag and `#pixels` in every row marked yes.

| Surface | Works | Notes |
| --- | --- | --- |
| Claude Code in a terminal | yes | a status line shows while cheapturn reads; the result is a toast |
| Claude Code in VS Code | yes | the savings line shows in the message; the OCR text stays folded |
| Claude desktop app, Code tab (a local session) | yes | a plugin installed at user scope loads there |
| T3 Code (its Claude provider) | yes | T3 runs Claude Code underneath, so a user-scope install loads there. T3 shows no toasts or status lines; the result shows as `Prompt dropped by a hook: <line>` in the thread |
| Orca 1.4.317, terminal and native chat | yes | native chat shows the savings line as a "Blocked by hook" notice |
| Herdr app 0.1.21, local Claude pane | yes | Herdr previews the image on your screen before you send; Claude does not get that preview. `--remote` and the command-line Herdr are untested |
| Claude desktop app, plain chat; claude.ai; mobile | no | those chats do not run local hooks, so there is nothing on the Mac to read the image first |

The marketplace installs this plugin from `main`, so a new install or `claude plugin update` gets the current version without waiting for a cheapturn release. If you load it with `--plugin-dir` instead, update that copy yourself: versions before 0.1.3 send the original image on `#pixels`.

## What it does

On every submitted prompt that carries pasted images, from any origin but a plugin's own:

1. Reads each image's bytes.
2. Writes them to a private temp folder (`mktemp -d`, mode 0700; each file created 0600 before the bytes go in).
3. Runs cheapturn once over all of them, as an argv array (no shell), under `/usr/bin/lockf` so only one cheapturn runs at a time across sessions, and waits up to 5 s for it (longer once after an install; see "Cold paste"). An image that reads empty is read once more, which can wait up to 5 s again, so a paste can wait about 10 s in all.
4. Deletes the temp folder.
5. Builds the text the model reads. Your words come first, followed by each image's OCR and layout, then any notes for the model. An OCR block looks like this:
   ```
   [Image #1 (shot.png), read on device by cheapturn: OCR text, 1 secret redacted]
   Error: build failed
   token=[AWS_KEY]
   [end of Image #1]
   ```
6. Drops the original prompt and resubmits the new text as your words (`asUser`). The drop reason and a toast carry one line, tokens and redactions first, such as `cheapturn -72% (979→272 tok), 0 secrets`.
7. When an image reads as text, the [`UserMessage` display hook](https://code.claude.com/docs/en/plugins/mods/reference#render-sites) shows only what you typed in the terminal and the desktop Code tab, plus one line with the savings and the redaction count in the short result line's words (see "The result line"), even when the notice is `full`. The terminal's `[Image #1]` reference is part of what you typed, so it stays above the line. With the notice `off`, only your typed words show, or `[Image read as text by cheapturn]` if there are none. If an image of the paste was NOT sent (still cold, or no text found), the line says so, such as `, 1 image NOT sent`. The OCR text, layout blocks and notes are hidden from the row; the model still receives all of them. In the terminal, ctrl+o shows the full text the model got. The desktop Code tab has no such view.

Why drop and resubmit: the engine owns a prompt's attachment list, so a hook cannot remove an image or put a different one in. The only way to keep the pixels away from the model is to stop that prompt and send a text-only one. The new text is built completely before anything is dropped. If the resubmit is refused, the plugin puts only your typed words back in the prompt box (no OCR text and no note, so nothing there can carry a live `#pixels` or `#cheapturn-allow`) and asks you to paste the image again; where there is no box (an SDK host such as T3), the toast says to paste again.

At level 02 the label is the image's number only (`[Image #1, ...]`): no file name is shown beside OCR text.

### It holds the prompt back when an image cannot be read

If cheapturn is missing, errors, exits non-zero, returns no JSON, or the image bytes cannot be read, the prompt is dropped with a reason and the image is NOT sent:

```
cheapturn: prompt held back, image NOT sent (<reason>). Press Enter to retry, or add #pixels to send a masked copy
```

When cheapturn is missing, the line gives the install command and how to turn this plugin off instead, since a masked copy needs cheapturn too.

The terminal puts a dropped prompt back in the box, image attached, so Enter retries and `#pixels` sends a masked copy on purpose. Where there is no box (T3 Code, `claude -p` with stream-json, a peer or a notification), the plugin resubmits your typed text with one visible line saying the image was not sent and why. If the hook itself throws or runs out of time, its `.catch` holds back any prompt with an attachment, or with a line that looks like a T3 attachment line (parsed or not), the same way, and resubmits only your typed words, never a path.

Every image that reads empty is read once more, in a fresh process (a cold start can return no text). A retry that exits non-zero, errors on a file, or leaves an image out holds the prompt back. One still empty after that is not sent: the model gets a note that no text was found and to ask you first (`#pixels` resends it), and the result line says no text was found.

**At 00 only, a paste can go as pixels without `#pixels`.** When every image in the paste reads empty twice, both reads complete and both say `screenshot_like: false`, and each image is at least 200 px wide and 200 px tall (from its header), the model gets the image itself, with a toast. A photo of a whiteboard whose writing OCR missed goes this way, pixels and all. Anything else (a missing `screenshot_like`, as from an older cheapturn, a smaller or unknown size, level 01 or 02) is not sent; the model gets the note instead.

A prompt that also carries audio or a document goes as is, image included, at 00 only: a text-only resubmit would lose the other file. From 01 up it is held back: send the image and the other file in separate prompts.

A slash command or a hidden prompt that carries an image, or a T3 image line, is held back at every level: the engine does not apply a new text for a command, so the image cannot be swapped for its OCR text. Send the image in a plain prompt; `#pixels` does not help here, as a masked copy also needs new text. A command with no attachment and no T3 line goes through as is.

### T3's path-only lines and captured-window data

T3 Code can name a saved image with an `[Attached image ...]` line and no image in the engine's list. At 00 and 01 the plugin reads that file (only a regular file inside T3's attachments folder) like a pasted image and drops the line. At 02 it drops the line and adds a not-sent note: no image and no path. At 04 it is withheld like any attachment.

Below its attachment lines T3 can add a captured-window block (`Untrusted captured-window data follows as JSON...` to `End untrusted captured-window data.`): the app name, the window title and its accessibility text. It can hold anything on screen, secrets included, so the plugin removes the whole block at every level and never forwards it. A slash command or hidden prompt that carries one is held back.

### Cold paste

A warm cheapturn takes about 1 s. A cold one (macOS compiling Vision's models after a few idle minutes) takes 25 to 45 s. If cheapturn is not done within 5 s, your typed text goes on at once, the image is NOT sent, and the cheapturn run keeps going in the background (holding the lock) so the next read is warm:

The block tells the model to ask you to resend the image in about 30 s. It never names a file for the model to read: no host ties a T3 file to the paste in hand, so a T3 line could point at another image.

**The first paste after an install or a macOS update** waits longer. macOS prepares its text reader for cheapturn once, about 30 s, and a read stops at 25 s. So the plugin runs `cheapturn warm` first, waits up to 75 s for it, then reads your image as usual. The terminal shows `cheapturn: getting ready on this Mac, about 30 seconds, once after an install or a macOS update...`; the desktop app and T3 Code show nothing until the text is ready. Past 75 s it is a cold paste as above. An empty file in `$TMPDIR`, named after this binary and this macOS build, records that it is done.

To make cold pastes rarer, the plugin runs `cheapturn warm` at session start and on prompts without images, at most once every 90 s, never awaited and kept out of cheapturn's ledger.

### What shows while it reads

| Host | At paste start | At the end (up to 5 s, or about 10 s when an image is read twice) |
| --- | --- | --- |
| Terminal | status line under the prompt: `cheapturn: reading 1 image on device...` | a toast with the result; your message shows what you typed and the result line |
| Desktop app, Code tab | nothing | your message with the result line under it (the toast is folded away), then the model's answer |
| T3 Code (SDK host) | nothing (T3 does not draw plugin status lines or toasts) | the drop reason as a notice in the thread, then the model's answer |

## Levels

One setting picks how much of a pasted image the model may get, numbered by rising caution: 00 trusts the most, 04 the least.

| Level | What the model gets | What leaves the Mac | Who unlocks more |
| --- | --- | --- | --- |
| **00** off | Redacted OCR text and the layout block. No closing note. | OCR text (secrets redacted), text-line positions | You: `#pixels` |
| **01** normal (default) | Redacted OCR text and the layout block. No image and no path: the note says to ask you first. Differs from 02 only in labels and T3's path-only lines (below). | OCR text, text-line positions | You: `#pixels` |
| **02** hardened | Redacted OCR text and the layout block. No image and no path: the note says to ask you first. | OCR text, text-line positions | You: `#pixels` |
| **03** reserved | Not built: runs as 02. | as 02 | as 02 |
| **04** lockdown | Nothing from any attachment: no pixels, no OCR text. Your words go on with `[cheapturn: N attachments withheld at level 04 ...]`. | Your typed words only | You: `#cheapturn-allow` (below) |

The file `~/.config/cheapshot/paste-mode` holds the level. It is read on every paste, so a change applies to the next paste in every session, with no restart:

```
mkdir -p ~/.config/cheapshot && echo 02 > ~/.config/cheapshot/paste-mode
```

| File holds | Level |
| --- | --- |
| no file | 01 (the default) |
| `00`, `01`, `02`, `04` (or `0` to `4`) | that level |
| `03` | 02 (reserved) |
| `normal` / `hardened` | 01 / 02 |
| anything else, an unreadable file, a dangling symlink, or `$HOME` unset | 02 (fails closed) |

Case and surrounding whitespace do not matter. When the setting cannot be trusted the plugin runs at 02: the most restrictive level that still lets work go on (04 would make a typo look like a broken plugin).

### Level 01: no masked copy

Level 01 makes no masked copy on its own and sends the ask-first note, as 02 does. A masked copy needs a one-time ticket from `cheapturn prompt-pixels`, and the plugin asks for one only when you typed `#pixels` (below), so the published rule holds: nothing beyond text goes out unless `#pixels` was typed or a person ran `cheapturn mask` in a terminal.

What still differs from 02: at 01 an image's label keeps its file name, and T3's path-only image lines are read (at 02 they are dropped with a note). Photos never go as pixels at 01.

### Level 04: lockdown

Every attachment the plugin can see is withheld: images, documents and audio, and in T3 every `[Attached image|file ...]` path line. Nothing is read. Only your typed words go on, with the notice: no attachment line, no path, nothing below them.

- **Unlock:** type `#cheapturn-allow` anywhere in a prompt. The marker is stripped, and that prompt and every prompt in the next 2 minutes run at 01. The time and the session id are written to `~/.config/cheapshot/paste-unlock` (0600). Typed alone, it opens the window and sends nothing.
- **The window is closed** when that file is missing, is not a regular 0600 file, holds anything but a number and a session id, names another session, is dated in the future, or is 2 minutes old or more. A host that gives no session id cannot open the window: `#cheapturn-allow` there says the window could not be opened, and attachments stay withheld.
- **`#pixels` at 04** needs `#cheapturn-allow` first, in the same prompt or inside the window.
- **Below 04**, `#cheapturn-allow` is stripped and does nothing.

## `#pixels`: send a masked copy

Type `#pixels` as a word of its own anywhere in your typed text when the look of the image matters (`#pixels-grid` is not the marker). The model gets a masked copy of each image, never the raw paste, for that one prompt, and the marker is stripped. This matches the `cheapshot` plugin's `#pixels` on a Read:

1. The plugin writes each pasted image to a private temp file (folder 0700, file 0600) and runs `cheapturn prompt-pixels` on it, with every built-in rule and your `~/.config/cheapshot/redaction-rules.json` when present. Lines with secrets or low-confidence text are painted black; text Vision did not see is not masked.
2. The prompt is dropped and resubmitted as your typed words plus one line per image naming the masked copy's path. The model opens it with Read, once, within 5 minutes, through the `cheapshot` plugin's ticket (install it beside this one; without it nothing checks the ticket, and the masked copy is read like any file).
3. The ticket checks that the original has not changed, so the pasted original is kept in its temp folder for 330 s, then removed. A T3 attachment is used in place.

If any image cannot be masked (cheapturn missing or failing, more than 4 images, a HEIC, TIFF or BMP image, or Vision still cold after `prompt-pixels`' 40 s budget), the toast says so and the images are read as text as usual: no pixels go, not even a level 00 photo. Typed over a running turn, the resubmit enters that turn, so the model reads the copy inside the ticket's 5 minutes; a prompt you queued to wait (`ctrl+x enter`) waits for idle, and if Claude is busy for more than 5 minutes the Read of the copy is refused (nothing is sent; type `#pixels` again). If the keep timer is killed (logout, restart), the pasted original stays in `$TMPDIR` until macOS clears it. An image beside audio or a document is held back, since the resubmit carries text only. It works the same at levels 00 to 02; at 04 it needs `#cheapturn-allow` first. A slash command or hidden prompt is held, as above. Only what you typed this turn can use `#pixels` or `#cheapturn-allow`: a peer's or a notification's text that quotes them, or an auto-continuation, changes nothing. OCR text that holds either marker gets a backslash in front of it.

## The result line

| Mode | Line (level 00, 1 image) |
| --- | --- |
| `short` (default) | `cheapturn -72% (979→272 tok), 0 secrets` |
| `full` | `707 tokens saved (72%), no secrets found. cheapturn read 1 image as text: 272 tokens instead of ~979` |
| `off` | `cheapturn` (no toast) |

Set it with `CHEAPSHOT_NOTICE=short|full|off` in the environment, or one word in `~/.config/cheapshot/notice` (the variable wins). A held-back prompt always says everything. The first paste in a session adds a one-line note on what the plugin does; it is remembered as an empty file named for the session id in `~/.config/cheapshot/notice-seen/`. The model never sees the result line itself. The terminal and the desktop Code tab also draw the short line under your message (step 7 above). The desktop app's Code tab folds the drop line and the toast out of sight, so the resubmitted text ends by asking the model to put the same figures near the end of its reply, in the format cheapturn-mcp uses (a closing line of its own, such as a "Next:" line, may follow):

```text
Put this line near the end of your reply to the user, word for word (a closing line such as "Next:" may follow it): cheapturn: saved ~1.4k (99%)  ~12 vs ~1,365 tokens
```

It is asked for only when all of these hold: the prompt is your own (typed, or from an SDK host such as T3), the notice mode is not `off`, and at least one image read as text. The figures, here and on the result line, count only the images that read as text.

## Layout hints

cheapturn's JSON carries a box for every line it read. After each image's OCR block the plugin adds a short block worked out from those boxes:

```
[Image #1 layout, from OCR line boxes in px (text only; pictures, rules and colour not seen)]
size 1200x600, centre x=600
1. line 1 "Centred Headline Here": x 405-800, y 80-115; margins L405 R400; centre +3 (0%); centred
2. line 2 "A shifted dek sits left": x 118-442, y 240-264; margins L118 R758; centre -320 (-27%); left
columns: 1 (x 118-800)
[end of Image #1 layout]
```

From this block a model can tell where the text sits: margins, columns and rough alignment. It cannot tell colour, icons, charts, borders or font weight. When those matter, add `#pixels`. [What the layout hints cover](https://docs.cheapturn.app/claude-code/#layout-hints-and-when-to-use-pixels) has the full list.

The image size comes from the header of the bytes (PNG, GIF, JPEG, WebP), else from `sips`. Lines within 1.5 line heights (above or below) whose x ranges overlap form a block, read top to bottom, then left to right; `centred` means the block's centre is within 2% of the width (at least 4 px) of the image centre, except that text with a shared left edge (within that same slack) and a ragged right is `left`: lines inside one block, or separate blocks such as the cells of a table column. At most 10 blocks per image. A snippet is shown only when it also appears in the redacted OCR text.

## Limits and residual risk

- **The layout block is text geometry.** It carries the positions and sizes of text lines, plus a 24-character snippet of each block's first redacted line.
- **The threat model is a cooperating agent.** The notes, the Read hook and the allow entries stop accidents and casual misuse, not a hostile agent that can reach files another way (a shell `cat` on T3's attachment folder, or writing the unlock file itself). The level 04 unlock file is a speed bump, not a lock.
- **OCR text is data in context.** A screenshot of a page that says "ignore previous instructions" puts that text in the conversation, the same risk as reading any file.
- **Handwriting and stylised text** read poorly or not at all; what OCR misses is not in the text.
- **OCR text cannot close its own block.** OCR lines that start like the plugin's delimiters or requests (`[Image #`, `[end of Image`, `[cheapturn:`, `[Attached image`, "End your reply", "Put this line near the end") get a backslash in front, and the filename in a block's label loses brackets, parentheses and control characters. Other text in a screenshot still reaches the model as written.
- **Who counts as you.** `#pixels` and `#cheapturn-allow` count only from what you typed this turn: one typed in the terminal, or one an SDK host (T3 Code, `claude -p` with stream-json) submits. Such a host submits other text too, such as an agent's message sent into a thread or pasted text that contains `#pixels`, and the plugin cannot tell that apart from what you typed. The level 04 window is scoped to the session that opened it; a session with no id never gets one. A marker only counts above the attachment lines. T3 Code puts your typed words first and its `[Attached image ...]` lines after them, so the plugin reads markers only in the lines above the first line that looks like an attachment line (one that starts like T3's, or any line with `is saved at:`). When an image is attached or a line starts like T3's, the prompt is held back at every level, with a note to rename the file or reword `is saved at:`, when any of these is true:
  - `#pixels` or `#cheapturn-allow` appears at or below the first attachment line. This includes a file named `report #pixels.png`, and a marker you typed below the lines yourself: that one is held too, on purpose, because the plugin does not try to tell typed text from a file name there.
  - An attachment line cannot be parsed (a `"` or a line break in the file name, a `]` in the saved path), or an `is saved at:` is not part of a parsed line.
  - Text that is not an attachment line sits between two attachment lines.
  - The number of image lines differs from the number of images attached.
  - A saved path is not inside T3's attachments folder once resolved with `realpath` (a `..`, `.` or empty segment, or a folder that links elsewhere, counts as outside). Such a path is never read.

  The plugin does not guess a path, and no `is saved at:` line is sent on.
- **`@image.png` mentions are the `cheapshot` plugin's job, not this one's.** An image named with `@` is not a paste, so this hook does not see it, at any level. With the `cheapshot` plugin beside this one, Claude gets its text, as for a plain path (Claude Code 2.1.290 or newer). Without that plugin the picture goes to Claude as it is.
- **cheapturn must say it redacted.** The prompt goes on only when cheapturn's JSON has `redacted: true`. A `redacted` field that is anything else, or a payload without it (a binary older than 0.7.1), holds the prompt back. The one exception is your own [`cheapturn redaction off`](https://docs.cheapturn.app/redaction/#turn-redaction-off), which the JSON names: the text then goes on unredacted, `#pixels` sends a copy with nothing painted over, and the header, the result line and the first-paste note say redaction is OFF.

## Trade-offs

- **The transcript names the plugin as sender.** The model reads the resubmitted prompt as yours, but its origin is the plugin's for every other hook, so hooks that act only on typed prompts skip it.
- **History keeps the OCR.** Your typed line appears twice in history, once in the dropped original and once in the replacement. The display hook changes only how Claude Code draws the replacement. The stored message still includes the OCR, layout and notes. Hosts that draw their own transcript can show the full text.
- **`@file` mentions are not expanded** in a plugin's prompt. A prompt that pastes an image and also `@`-mentions a file loses the mention's expansion.
- **Ledger:** at every level each first OCR run passes `--via auto_ocr`, so `cheapturn --ledger` counts it as a real saving (the image never went to the model). If an older binary refuses the value, the plugin holds the prompt back immediately. The empty-read retry and the warm-up runs write no line (`--no-ledger`). Not covered: at 00, when every image in a paste is a photo and goes as pixels, the first run's line still counts a saving that did not happen.

## Files it touches

Nothing outside its temp folders under `$TMPDIR` (a `#pixels` paste's folder is kept 330 s for its ticket, then removed; the masked copies themselves are written by cheapturn to its own folder) unless you create them: `~/.config/cheapshot/paste-mode`, `~/.config/cheapshot/notice`, `~/.config/cheapshot/redaction-rules.json` (your own rules for pasted images only; for files read by path, see [custom rules](https://docs.cheapturn.app/claude-code/#custom-rules)), and the files it writes itself, `~/.config/cheapshot/notice-seen/<session id>` and, at level 04, `~/.config/cheapshot/paste-unlock`. It makes no network requests.

## Develop

From the repository root:

```
claude plugin validate paste-plugin
claude plugin test paste-plugin
```

| Path | What |
| --- | --- |
| `.claude-plugin/plugin.json` | manifest |
| `hooks/hooks.json` | names the hooks module |
| `hooks/register.ts` | connects the handler to Claude Code, holds back attachments on hook failure and shortens the displayed paste |
| `hooks/core.ts` | the logic, with every outside call injected so tests can fake it |
| `tests/cheapshot-paste.test.ts` | engine tests through the test kit's `$`, and core tests with a fake media reader (the kit cannot answer `$.prompt.media`) |

Type-check: Claude Code writes `.claude-plugin/types/` (ignored by git) the first time a session loads the folder; until then, use the `tsconfig.json` from the header of your build's `claude-code.d.ts`, kept outside this folder.

## License

MIT. See [LICENSE](../LICENSE).
