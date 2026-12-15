# cheapshot-paste

A Claude Code plugin for pasted images. When you paste a screenshot into a prompt, the model gets cheapshot's text instead of the image's pixels. cheapshot reads the image on your Mac with Apple's Vision OCR and redacts secrets before the text reaches the model, so a screenshot of a terminal, a settings pane or an error dialog costs text tokens, not image tokens, and a key in the screenshot never leaves the machine. At level 01, the default, the model is also shown a masked copy of the image, with secret and low-confidence lines blacked out (see "Levels").

> **Beta.** Redaction is best-effort: an OCR misread or an unfamiliar format can leave a secret unmasked. Read "Limits and residual risk" before you rely on it.

It is a hooks module (a plugin whose `hooks/hooks.json` names a TypeScript module). A plain `UserPromptSubmit` hook cannot remove a pasted image, only add text beside it, so without this plugin a paste reaches the model as pixels, unredacted.

## Who it is for: screenshots of words, not layout

Use it when the words in a screenshot are what the model needs: terminal output, error dialogs, settings panes, docs, dashboards, tickets, chat. The model gets the words at a fraction of the tokens, with secrets redacted.

It is not for visual work on its own. From text alone the model cannot see colour, spacing, icons, charts or how a design looks. Two things help: every paste carries a short layout block worked out from the OCR line boxes (margins, offset from centre, an alignment guess, columns), and at level 01 (the default) the model opens a masked copy of the image. When the raw look is the question, add `#pixels` to that prompt and the image goes as it is.

## Requirements

| Need | Why |
| --- | --- |
| macOS 13 or newer | Vision OCR runs on the Mac |
| The cheapshot binary: `brew install all-caps-dev/tap/cheapshot` | does the OCR, the redaction and the masking. The plugin looks for it in `/opt/homebrew/bin` and `/usr/local/bin`, then with `which cheapshot`. Without it every paste is held back. |
| A Claude Code build that runs hooks modules | tested on Claude Code 2.1.346 |
| The `cheapshot` plugin from this same marketplace (recommended) | level 01's masked copy is opened through its Read hook, and a cold paste is read with its `cheapshot_ocr` tool. Without it, use level 02 (see "Levels"). |

## Install

At the prompt of a terminal Claude Code session:

```
/plugin install cheapshot-paste --marketplace all-caps-dev/cheapshot
```

Answer `y` to add the marketplace, then pick a scope (user scope loads it in every session). From a shell:

```
claude plugin install cheapshot-paste --marketplace all-caps-dev/cheapshot
```

Install the `cheapshot` plugin beside it the same way (`cheapshot` in place of `cheapshot-paste`), or see the [main README](../README.md#claude-code).

In the Claude desktop app, where `/plugin` does not run: click **+** next to the prompt box, then **Plugins**, **Add marketplace** with `all-caps-dev/cheapshot`, then **Add plugin** and pick `cheapshot-paste`.

To try it for one session with nothing installed, from a clone of this repository:

```
claude --plugin-dir paste-plugin
```

Paste a screenshot with some text in it and ask: "Did you get an image block or text? Quote what it says." The model should say it got text and quote the OCR, and a line shows the tokens saved.

## Where it works

| Surface | Works | Notes |
| --- | --- | --- |
| Claude Code in a terminal | yes | a status line shows while cheapshot reads; the result is a toast |
| T3 Code (its Claude provider) | yes | T3 runs Claude Code underneath, so a user-scope install loads there. T3 shows no toasts or status lines; the result shows as `Prompt dropped by a hook: <line>` in the thread |
| Claude desktop app, Code tab (a local session) | yes | a plugin installed at user scope loads there |
| Claude desktop app, plain chat; claude.ai; mobile | no | those chats do not run local hooks, so there is nothing on the Mac to read the image first |

## What it does

On every submitted prompt that carries pasted images, from any origin but a plugin's own:

1. Reads each image's bytes.
2. Writes them to a private temp folder (`mktemp -d`, mode 0700; each file created 0600 before the bytes go in).
3. Runs cheapshot once over all of them, as an argv array (no shell), under `/usr/bin/lockf` so only one cheapshot runs at a time across sessions, and waits at most 5 s (see "Cold paste").
4. Deletes the temp folder.
5. Builds the new prompt: what you typed, then one block per image, then a layout block per image and one closing note by level:
   ```
   [Image #1 (shot.png), read on device by cheapshot: OCR text, secrets redacted (1)]
   Error: build failed
   token=[AWS_KEY]
   [end of Image #1]
   ```
6. Drops the original prompt and resubmits the new text as your words (`asUser`). The drop reason and a toast carry one line, tokens and redactions first, such as `cheapshot -72% (979→272 tok), 0 secrets`.

Why drop and resubmit: the engine owns a prompt's attachment list, so a hook cannot remove an image or put a different one in. The only way to keep the pixels away from the model is to stop that prompt and send a text-only one. The new text is built completely before anything is dropped. If the resubmit is refused, the plugin puts the text back in the prompt box; where there is no box (an SDK host such as T3), the toast says to paste again.

### It holds the prompt back when an image cannot be read

If cheapshot is missing, errors, returns no JSON, or the image bytes cannot be read, the prompt is dropped with a reason and the image is NOT sent:

```
cheapshot: prompt held back, image NOT sent (<reason>). Press Enter to retry, or add #pixels to send the image itself
```

The terminal puts a dropped prompt back in the box, image attached, so Enter retries and `#pixels` sends it on purpose. Where there is no box (T3 Code, `claude -p` with stream-json, a peer or a notification), the plugin resubmits your typed text with one visible line saying the image was not sent and why. If the hook itself throws or runs out of time, its `.catch` holds back any prompt with an attachment the same way.

Every image that reads empty is read once more, in a fresh process (a cold start can return no text). One still empty after that is not sent: the model gets a note that no text was found and to ask you first (`#pixels` resends it), and the result line says no text was found. Two cases go through unchanged at levels 00 and 01 only:

- a paste where every image is a photo with no text in it: the model gets the pixels, with a toast. At 02 the photos are not sent; the model gets the note instead;
- a prompt that also carries audio or a document: a text-only resubmit would lose it, so it goes as is, image included, with a toast. At 02 it is held back: send the image and the other file in separate prompts.

A slash command or a hidden prompt that carries an image is held back at every level: the engine does not apply a new text for a command, so the image cannot be swapped for its OCR text. Send the image in a plain prompt, or add `#pixels` to send it with the command. A command with no attachment goes through as is.

### Cold paste

A warm cheapshot takes about 1 s. A cold one (macOS compiling Vision's models after a few idle minutes) takes 25 to 45 s. If cheapshot is not done within 5 s, your typed text goes on at once, the image is NOT sent, and the cheapshot run keeps going in the background (holding the lock) so the next read is warm:

- In T3 Code at levels 00 and 01, the block names T3's own saved file for the image (under `~/.t3/userdata/attachments/`) and tells the model to read it with the `cheapshot_ocr` tool, which waits out the cold start and redacts.
- Anywhere else, and always at level 02, the block tells the model to ask you to resend the image in about 30 s.

To make cold pastes rarer, the plugin warms Vision with a blank image at session start and on prompts without images, at most once every 90 s, never awaited and kept out of cheapshot's ledger.

### What shows while it reads

| Host | At paste start | At the end (5 s at most) |
| --- | --- | --- |
| Terminal | status line under the prompt: `cheapshot: reading 1 image on device...` | a toast with the result |
| T3 Code (SDK host) | nothing (T3 does not draw plugin status lines or toasts) | the drop reason as a notice in the thread, then the model's answer |

## Levels

One setting picks how much of a pasted image the model may get, numbered by rising caution: 00 trusts the most, 04 the least.

| Level | What the model gets | What leaves the Mac | Who unlocks more |
| --- | --- | --- | --- |
| **00** off | Redacted OCR text and the layout block. No closing note. | OCR text (secrets redacted), text-line positions | You: `#pixels` |
| **01** normal (default) | Redacted OCR text, the layout block, and a masked copy the plugin has already made. The note tells the model to Read it before answering. | OCR text, text-line positions, and the masked pixels (redacted and low-confidence lines painted black, metadata stripped) | You: `#pixels` |
| **02** hardened | Redacted OCR text and the layout block. No image and no path: the note says to ask you first. | OCR text, text-line positions | You: `#pixels` |
| **03** reserved | Not built: runs as 02. | as 02 | as 02 |
| **04** lockdown | Nothing from any attachment: no pixels, no OCR text. Your words go on with `[cheapshot: N attachments withheld at level 04 ...]`. | Your typed words only | You: `#cheapshot-allow` (below) |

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

### Level 01: the masked copy

At 01 the plugin runs `cheapshot mask` itself, right after the OCR and under the same lock. In T3 Code it masks T3's own saved file (only when the path sits under `~/.t3/userdata/attachments/`, has no `..`, and is a regular file, not a link); elsewhere it masks its own temp file, which is deleted in the same paste. `cheapshot mask` writes a re-encoded PNG with no metadata to a private folder under `$TMPDIR`, plus a one-shot allow entry bound to that copy's SHA-256 that lasts 5 minutes. The closing note gives the model only the masked copy's path, and the `cheapshot` plugin's Read hook approves that one Read without a prompt. If masking fails, the paste goes on as text with the ask-first note.

**Why a Read and not an attachment.** A plugin cannot put an image into a prompt: the attachment list is the engine's to set, pasted images are not expanded for a plugin's own prompt, and the other routes (extra context, appended rows) carry text only. So the plugin does all the work and the model makes one Read that needs no approval.

### Level 04: lockdown

Every attachment the plugin can see is withheld: images, documents and audio, and in T3 every `[Attached image|file ...]` path line. Nothing is read.

- **Unlock:** type `#cheapshot-allow` anywhere in a prompt. The marker is stripped, and that prompt and every prompt in the next 2 minutes run at 01. The time and the session id are written to `~/.config/cheapshot/paste-unlock` (0600). Typed alone, it opens the window and sends nothing.
- **The window is closed** when that file is missing, is not a regular 0600 file, holds anything but a number and a session id, names another session, is dated in the future, or is 2 minutes old or more. A host that gives no session id writes and accepts the time alone.
- **`#pixels` at 04** needs `#cheapshot-allow` first, in the same prompt or inside the window.
- **Below 04**, `#cheapshot-allow` is stripped and does nothing.

## `#pixels`: send the image itself

Type `#pixels` anywhere in the prompt when the raw image matters. The images go to the model as they are, unmasked, for that one prompt, and the marker is stripped. It works the same at levels 00 to 02; at 04 it needs `#cheapshot-allow` first. Only your own prompt can use `#pixels` or `#cheapshot-allow`: a peer's or a notification's text that quotes them changes nothing.

## The result line

| Mode | Line (level 00, 1 image) |
| --- | --- |
| `short` (default) | `cheapshot -72% (979→272 tok), 0 secrets` |
| `full` | `707 tokens saved (72%), no secrets found. cheapshot read 1 image as text: 272 tokens instead of ~979` |
| `off` | `cheapshot` (no toast) |

Set it with `CHEAPSHOT_NOTICE=short|full|off` in the environment, or one word in `~/.config/cheapshot/notice` (the variable wins). A held-back prompt always says everything. The first paste in a session adds a one-line note on what the plugin does; it is remembered as an empty file named for the session id in `~/.config/cheapshot/notice-seen/`. The model never sees the result line itself. Some hosts (the desktop app's Code tab) fold the drop line and the toast out of sight, so the resubmitted text ends by asking the model to put the same figures near the end of its reply, in the format cheapshot-mcp uses (a closing line of its own, such as a "Next:" line, may follow):

```text
Put this line near the end of your reply to the user, word for word (a closing line such as "Next:" may follow it): cheapshot: saved ~1.4k (99%)  ~12 vs ~1,365 tokens
```

It is asked for only when all of these hold: the prompt is your own (typed, or from an SDK host such as T3), the notice mode is not `off`, at least one image read as text, and the model is not told to Read a masked copy (level 01, where it pays the image tokens too). The figures, here and on the result line, count only the images that read as text.

## Layout hints

cheapshot's JSON carries a box for every line it read. After each image's OCR block the plugin adds a short block worked out from those boxes:

```
[Image #1 layout, from OCR line boxes in px (text only; pictures, rules and colour not seen)]
size 1200x600, centre x=600
1. line 1 "Centred Headline Here": x 405-800, y 80-115; margins L405 R400; centre +3 (0%); centred
2. line 2 "A shifted dek sits left": x 118-442, y 240-264; margins L118 R758; centre -320 (-27%); left
columns: 1 (x 118-800)
[end of Image #1 layout]
```

The image size comes from the header of the bytes (PNG, GIF, JPEG, WebP), else from `sips`. Lines within 1.5 line heights whose x ranges overlap form a block; `centred` means the block's centre is within 2% of the width (at least 4 px) of the image centre. At most 10 blocks per image. A snippet is shown only when it also appears in the redacted OCR text.

## Limits and residual risk

- **OCR is the mask.** `cheapshot mask` blacks out only lines OCR read and a rule flagged, or lines under the confidence floor. What OCR cannot read is never masked: QR codes, faces, photos inside the screenshot, handwriting. A secret OCR reads only partly can slip through. Use level 02 for screenshots that may hold what OCR cannot see.
- **The layout block is text geometry.** It carries the positions and sizes of text lines, plus a 24-character snippet of each block's first redacted line.
- **Level 01 relies on the `cheapshot` plugin.** Its Read hook honours the masked copy's allow entry and redacts a Read of the raw image. Without that plugin, nothing stops a Read of T3's attachment file: use 02.
- **The threat model is a cooperating agent.** The notes, the Read hook and the allow entries stop accidents and casual misuse, not a hostile agent that can reach files another way (a shell `cat` on T3's attachment folder, or writing the unlock file itself). The level 04 unlock file is a speed bump, not a lock.
- **A cold paste in T3 names T3's file at 00 and 01**, for `cheapshot_ocr`, which returns redacted text. At 02 a cold paste gets the resend note and no path.
- **OCR text is data in context.** A screenshot of a page that says "ignore previous instructions" puts that text in the conversation, the same risk as reading any file.
- **Handwriting and stylised text** read poorly or not at all; whatever OCR misses is also never masked.
- **OCR text cannot close its own block.** OCR lines that start like the plugin's delimiters or requests (`[Image #`, `[end of Image`, `[cheapshot:`, `[Attached image`, "End your reply", "Put this line near the end") get a backslash in front, and the filename in a block's label loses brackets, parentheses and control characters. Other text in a screenshot still reaches the model as written.
- **Who counts as you.** `#pixels` and `#cheapshot-allow` count only from your own prompt: one typed in the terminal, or one an SDK host (T3 Code, `claude -p` with stream-json) submits. Such a host submits other text too, such as an agent's message sent into a thread or pasted text that contains `#pixels`, and the plugin cannot tell that apart from what you typed. The level 04 window is scoped to the session that opened it, when the host gives a session id.
- **`@image.png` mentions are not covered.** An image pulled in by an `@` mention is expanded by the engine, not pasted, and is likely not seen by this hook (not confirmed). Paste the image instead, or use level 02 or 04 with care.
- **cheapshot must say it redacted.** When cheapshot's JSON has a `redacted` field that is not `true`, the prompt is held back. A binary that does not write the field is trusted to redact, as every release so far does.

## Trade-offs

- **The transcript names the plugin as sender.** The model reads the resubmitted prompt as yours, but its origin is the plugin's for every other hook, so hooks that act only on typed prompts skip it.
- **Your typed line appears twice in history:** the dropped original, then the resubmitted text with the OCR blocks.
- **`@file` mentions are not expanded** in a plugin's prompt. A prompt that pastes an image and also `@`-mentions a file loses the mention's expansion.
- **Ledger:** at levels 00 and 02 each OCR run passes `--via auto_ocr`, so `cheapshot --ledger` counts it as a real saving (the image never went to the model). At level 01 (and 04 inside an unlock window, which runs as 01) it passes `--via prompt_hook`, which the ledger reports apart and does not count: the model then Reads a masked copy and pays image tokens too. A binary older than 0.7.1 refuses those values; the run is repeated once without one and the line is written untagged, which the ledger counts as a real saving. The empty-read retry, the warm-up runs and the mask runs write no line (`--no-ledger`). Not covered: at 00 and 01, when every image in a paste is a photo and goes as pixels, the first run's line still counts a saving that did not happen.

## Files it touches

Nothing outside its temp folders under `$TMPDIR` unless you create them: `~/.config/cheapshot/paste-mode`, `~/.config/cheapshot/notice`, `~/.config/cheapshot/redaction-rules.json` (read when present, as the `cheapshot` plugin does), and the files it writes itself, `~/.config/cheapshot/notice-seen/<session id>` and, at level 04, `~/.config/cheapshot/paste-unlock`. It makes no network requests.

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
| `hooks/register.ts` | wires the engine's `$` into the handler; its `.catch` holds back a prompt with attachments |
| `hooks/core.ts` | the logic, with every outside call injected so tests can fake it |
| `tests/cheapshot-paste.test.ts` | engine tests through the test kit's `$`, and core tests with a fake media reader (the kit cannot answer `$.prompt.media`) |

Type-check: Claude Code writes `.claude-plugin/types/` (ignored by git) the first time a session loads the folder; until then, use the `tsconfig.json` from the header of your build's `claude-code.d.ts`, kept outside this folder.

## License

MIT. See [LICENSE](../LICENSE).
