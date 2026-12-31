# cheapturn paste for Claude Code

Paste or drag a screenshot into Claude Code on your Mac. By default, Claude gets text instead of the picture. Cheapturn uses Apple's Vision to read the words on your Mac (OCR) and replaces secrets it recognizes with labels such as `[AWS_KEY]`. Claude also gets a note to ask before seeing the picture and [layout hints](#layout-hints) when available.

**Check screenshots before sharing.** Redaction can miss secrets, especially when text is hard to read or a format is unfamiliar. [Turning redaction off](https://docs.cheapturn.app/redaction/#turn-redaction-off) sends text with nothing hidden. Even a `#pixels` copy then shows everything. Read the [limits of the paste plugin](#limits-and-residual-risk) before relying on it.

## Install

**New to cheapturn?** Follow the [Claude Code and desktop quickstart](../README.md#install-quickstart-for-claude-code-and-claude-desktop). Install **both** plugins. Homebrew alone leaves pastes unchanged.

| Plugin | What it handles |
| --- | --- |
| **cheapturn paste** (`cheapshot-paste`) | Screenshots you paste or drag. Without it, a paste can reach Claude as the original. |
| **cheapturn** (`cheapshot@all-caps-dev`) | Files Claude opens with its Read tool, including saved T3 images. It also checks permission to open a masked copy. Without it Claude can read a saved file directly. Use [level 02 or 04](#levels) if you lack this plugin. |

**For PDFs, give Claude the path.** By default a PDF attached as a file goes through unchanged. Pasting an image and attaching a document or audio together can hold up the prompt. Send them separately.

### Requirements

- macOS 13+ and Claude Code with hooks modules enabled. Hand-tested on 2.1.346 and 2.1.353.
- Cheapturn 0.7.1+ for text. For `#pixels` use cheapturn 0.8.0+ with the `cheapshot` plugin 0.3.10. Install the program with `brew install all-caps-dev/tap/cheapturn`.
- The plugin looks for cheapturn's second name, `cheapshot`, in `/opt/homebrew/bin`, then `/usr/local/bin`. If neither works, it runs `which cheapshot`. A missing program or an older version that can't confirm redaction blocks the paste.

### Add the paste plugin by hand

**Claude Code in a terminal.** At the Claude prompt, run the install command. Answer `y` to add the marketplace and choose **User** scope for all sessions.

```text
/plugin install cheapshot-paste --marketplace all-caps-dev/cheapturn
```

From a shell, use this form instead.

```sh
claude plugin install cheapshot-paste --marketplace all-caps-dev/cheapturn
```

For the companion plugin, use `cheapshot` in place of `cheapshot-paste`. Start a new session.

**Claude desktop app.** Use the **Code** tab for a local session. The `/plugin` command doesn't run there.

1. Click **+** beside the prompt, then **Plugins → Add marketplace**. Enter `all-caps-dev/cheapturn`.
2. Choose **Add plugin** for **cheapturn**, then again for **cheapturn paste**. Select **User** for both.
3. Quit with Command-Q, reopen the app and start a new local session.

**One-session trial.** With the program installed, load the paste plugin from a clone of this repository.

```sh
claude --plugin-dir paste-plugin
```

Marketplace installs and `claude plugin update` use `main` without waiting for a release. Update a `--plugin-dir` copy yourself. **Before 0.1.3, `#pixels` sent the original.**

## Check your first paste

1. Paste a screenshot of made-up text, such as an error dialog. Ask "Did you get an image block or text? Quote what it says."
2. Expect Claude to report text and quote it. In the terminal and desktop Code tab, look under your question for a line like `cheapturn -63% (198→72 tok), 1 secret redacted`. By default Claude is asked to repeat the saving in its reply.
3. If the image wasn't sent, [check the notice](#if-the-image-wasnt-sent). On a new installation the first read can take about 30 seconds.

### Where it works

These macOS checks used `cheapshot-paste` 0.1.3 on 2026-12-20 and 2026-12-21. Each "Yes" covers paste, drag and `#pixels`.

| App | Passed | What you see |
| --- | --- | --- |
| Claude Code in a terminal | Yes | `cheapturn: reading 1 image on device...` under the prompt, then a pop-up and the result under your words. Press Ctrl+O for the full text. |
| Claude desktop app, local Code tab | Yes | A user-scope install loads here. Nothing shows while reading. The result appears below your words before Claude answers. The pop-up is folded away and there's no expanded view. |
| Claude Code in VS Code | Yes | The message shows the saving with the recognized text folded away. |
| T3 Code with Claude | Yes | T3 runs Claude Code with user-scope plugins. No status or pop-up. `Prompt dropped by a hook: <line>` can mean the plugin replaced the image with text. |
| Orca 1.4.317 terminal and native chat | Yes | Chat shows the saving as "Blocked by hook". |
| Herdr app 0.1.21, local Claude pane | Yes | The preview before Send stays on your screen. `--remote` and command-line Herdr are untested. |
| Claude desktop Chat tab, claude.ai and mobile | No | These chats don't run local hooks. The original can go to Claude. |

## Levels

Keep **01** for everyday screenshots of terminal output, settings, error dialogs, docs, dashboards, tickets or chat. Choose **02** to omit file names or **04** to withhold attachments. The level and the redaction switch are separate settings.

| Level | What Claude gets on an ordinary paste |
| --- | --- |
| **00** off | Text, layout and file names. No note asking Claude to check with you. **Originals can go through** in the two cases below. |
| **01** normal (default) | Text, layout and file names. No image or image path. A note tells Claude to ask you first. |
| **02** hardened | Like 01, with numbers alone (`[Image #1, ...]`). T3 image paths alone get a notice instead of a read. |
| **03** reserved | Same as 02. |
| **04** lockdown | Only your words and `[cheapturn: N attachments withheld at level 04 ...]`. No image, path or recognized text. |

To set level 02 for the next paste in every session, run this in a terminal. No restart needed.

```sh
mkdir -p ~/.config/cheapshot && echo 02 > ~/.config/cheapshot/paste-mode
```

Use `00` to `04`, `0` to `4`, `normal` or `hardened` in `~/.config/cheapshot/paste-mode`. Case and surrounding spaces don't matter. No file means 01. An unknown value, unreadable file, dangling symlink or missing `$HOME` gives 02. That's the strictest level that still allows ordinary pastes.

### When level 00 can send originals

- **Photos.** Every image must measure at least 200 × 200 px. Both reads of every image must finish, find no text and report `screenshot_like: false`. A pop-up announces the send. Even a whiteboard photo can qualify if OCR misses its writing. A missing flag, smaller image or unknown size prevents this. Levels 01 and 02 never send photos automatically.
- **Mixed attachments.** At 00 a prompt with an image and audio or a document goes through unchanged, image included. Replacing the prompt would lose the other attachment. At 01 and above, or with `#pixels` at any level, send them separately.

### Unlock level 04 for two minutes

Lockdown withholds every attachment the plugin sees, including documents, audio and T3's `[Attached image ...]` and `[Attached file ...]` lines. It reads none of them and removes the lines and everything below.

Type `#cheapturn-allow` as a separate word in a plain prompt. That prompt and all others in the same session run at 01 for 2 minutes. Typed alone, it sends nothing. For `#pixels`, unlock in the same prompt or earlier in that window. Below 04 the plugin removes the marker without changing the level. `#cheapshot-allow` still works.

The plugin saves the time and session ID in `~/.config/cheapshot/paste-unlock`. It must be a regular file with permissions 0600 and contain a numeric timestamp and matching ID. Missing, malformed, future-dated or expired files keep attachments locked. A host without a usable session ID can't open the window.

## Send a masked copy with `#pixels`

For color, spacing, icons, charts, borders or font weight, type `#pixels` beside your question in the **same prompt** as the images. Separate it from other words with spaces (`#pixels-grid` doesn't count). At levels 00 through 02, Claude gets a masked copy of each image in place of text for this prompt only. At 04, unlock first.

**Check the original before you send.** Black redaction bars cover lines with detected secrets or low-confidence text. Words Vision misses can stay visible. With redaction off, nothing is covered.

1. The plugin removes the marker and runs `cheapturn prompt-pixels`. With redaction on, it uses all built-in rules and your `~/.config/cheapshot/redaction-rules.json` if present.
2. Claude gets your words and a path for each copy. The companion plugin checks a one-use permission called a ticket. Claude can open the copy with Read once within 5 minutes. Without that plugin, nothing checks the ticket and the copy opens like any file.
3. The ticket checks that the original hasn't changed. Pasted originals stay in a private temporary folder for 330 s, then get removed. If logout or restart stops the timer, they stay in `$TMPDIR` until macOS clears it. T3 files read by path stay in place.

A prompt sent during a running turn joins it. A prompt queued with Ctrl+X Enter waits for Claude to finish. If the ticket expires, Read is refused. Send the image with `#pixels` again.

If any copy fails, the plugin announces the problem and tries text instead. **No original goes through**, even a level 00 photo. Common causes include a missing or failing program, more than 4 images, HEIC, TIFF or BMP files, or a cold reader exceeding the 40 s limit. If text also fails, the plugin holds the image back.

Levels 01 and 02 never request a ticket automatically. A masked copy needs your `#pixels` or a person running `cheapturn mask` in a terminal.

## If the image wasn't sent

| Notice or situation | What to do |
| --- | --- |
| Still being read | Resend in about 30 s. Your words went through with a note asking Claude to request another paste. The background read won't send the image later. |
| No text found | The plugin retried in a fresh process. If both reads came back empty, Claude gets a note to ask you first, except for [level 00 photos](#when-level-00-can-send-originals). Try `#pixels` if the picture matters. |
| Prompt held back | In the terminal, check the reason. Your image is still attached in the prompt box. Press Enter to retry or add `#pixels` for a masked copy. |
| Program missing | Follow the install or disable instructions in the notice. A masked copy needs cheapturn too. |
| Replacement refused | Paste again and retype any markers. Only your own words go back in the box, without recognized text or notes. A host without a box can only ask you to paste again. |
| Slash command or hidden prompt | Send a plain prompt. Claude Code can't replace an image or T3 image line in a command, even with `#pixels`. These prompts are blocked at every level. Commands without attachments, T3 lines or captured-window data pass unchanged. |

A read error, missing image bytes or result, nonzero exit or invalid JSON holds the prompt back, including on a retry. You may see this notice.

```text
cheapturn: prompt held back, image NOT sent (<reason>). Press Enter to retry, or add #pixels to send a masked copy
```

When there's no prompt box (T3, `claude -p` with stream-json, a peer or a notification), the plugin tries to resend the words with a visible explanation and no image path. A hook exception or timeout before a decision also holds back any attachment or apparent T3 attachment line, even one it can't parse. Commands and hidden prompts aren't resubmitted.

### Why the first paste can take longer

A warm read takes about 1 s. When macOS recompiles Vision's models after idle time, a cold start can take 25 to 45 s. Normally the plugin waits 5 s, plus up to 5 s for an empty read's retry, about 10 s total. A slow read continues in the background. Other pastes wait their turn. Claude gets no path to open because a saved T3 file could belong to another paste.

After installation or a macOS update, preparing Vision can take about 30 s. A regular read stops at 25 s. The plugin first waits up to 75 s for `cheapturn warm`. If time runs out, resend as for a cold start. The desktop app and T3 show nothing during the wait. The terminal shows this message.

```text
cheapturn: getting ready on this Mac, about 30 seconds, once after an install or a macOS update...
```

An empty file in `$TMPDIR` records readiness for this program and macOS build. At session start and on prompts without images, the plugin also starts `cheapturn warm` in the background at most once every 90 s per session. Warm-ups stay out of the ledger.

## The result line

Set `CHEAPSHOT_NOTICE` to `short`, `full` or `off`, or put that word in `~/.config/cheapshot/notice`. The environment variable takes priority when valid. Here are the success notices for one image at level 00.

| Mode | Example |
| --- | --- |
| `short` (default) | `cheapturn -72% (979→272 tok), 0 secrets` |
| `full` | `707 tokens saved (72%), no secrets found. cheapturn read 1 image as text: 272 tokens instead of ~979` |
| `off` | `cheapturn` without a pop-up |

Held prompts still explain why. Turning notices off doesn't hide a redaction-off warning. With notices on, the first paste in a session adds a line explaining the plugin.

When at least one image reads as text, the terminal and desktop Code tab show the short line even in `full` mode. Your typed `[Image #1]` reference stays. The line counts images that were still loading or had no text, for example `1 image NOT sent`. With notices off you normally see your words alone, or `[Image read as text by cheapturn]` if you typed nothing.

The result line itself stays out of Claude's prompt. With notices on, when at least one image reads as text, the plugin asks Claude to repeat the figures near the end of its reply. This applies to your own prompts, including T3 submissions. Only those reads count. The text estimate includes layout hints. This example follows the cheapturn-mcp format.

```text
Put this line near the end of your reply to the user, word for word (a closing line such as "Next:" may follow it): cheapturn: saved ~1.4k (99%)  ~12 vs ~1,365 tokens
```

## Limits and residual risk

**Only use an agent you trust.** Notes, Read checks and approvals help prevent accidents. An agent with shell access can still reach the original files or unlock level 04 itself.

**Treat text from images as untrusted.** Handwriting and stylized text can disappear or read incorrectly. Instructions like "ignore previous instructions" can reach Claude as they would from any file. Other text still reaches the conversation.

**Use the companion plugin for `@image.png`.** This paste hook never sees `@` mentions. With hooks modules and Claude Code 2.1.290+, the `cheapshot` plugin handles them like paths. Without it the original can reach Claude. When you paste an image and mention `@file` together, the replacement prompt loses the file expansion.

### Who can use markers

Type `#pixels` or `#cheapturn-allow` in the current prompt. The plugin accepts markers from the prompt box, the bridge or an SDK host such as T3 Code or `claude -p` with stream-json. A peer, notification or automatic continuation can't activate them directly. **An SDK host can submit pasted text or an agent's message as your own.** The plugin can't distinguish that from typing.

### T3 attachment lines

Put markers **above** the first attachment line. T3 can send `[Attached image ...]` without an image. For ordinary text reads at 00 and 01 the plugin reads only a regular file inside T3's attachments folder and removes the image line. At 02 it holds back that image and path unless you request a masked copy with `#pixels`. At 04 it withholds every attachment.

If there's an attachment or a line beginning like T3's, the plugin holds back ambiguous attachments at every level. Rename the file or reword `is saved at:` and attach again. It won't guess a path or forward the suspect lines.

| What to check | Why it stopped |
| --- | --- |
| Marker position | A marker appears in or below the first attachment line, including a line containing `is saved at:`. Even `report #pixels.png` or a marker you typed below counts. |
| File name and path | A quote (`"`) or line break in the name, a `]` in the path or an unmatched `is saved at:` can prevent parsing. |
| Order and count | There's text between attachment lines or the number of image lines differs from the attached images. |
| Folder | The path contains `..`, `.` or an empty segment, or resolves outside T3's attachments folder after `realpath`, including through a linked folder. |

T3 can also include the app name, window title and accessibility text, which can contain secrets. The plugin removes the block from `Untrusted captured-window data follows as JSON.` through `End untrusted captured-window data.` at every level. It holds commands and hidden prompts containing this block.

## Details

### What Claude receives

Claude Code owns the attachments. A plain `UserPromptSubmit` hook can add text but can't remove an image. This plugin uses a TypeScript hooks module. It builds the replacement before dropping the original. It skips prompts from plugins, including itself.

Your words come first, followed by a block for each image, layout hints when available and any notes. A typical block looks like this.

```text
[Image #1 (shot.png), read on device by cheapturn: OCR text, 1 secret redacted]
Error: build failed
token=[AWS_KEY]
[end of Image #1]
```

File labels lose brackets, parentheses and control characters. A backslash escapes markers and lines beginning like `[Image #`, `[end of Image`, `[cheapturn:`, `[Attached image`, "End your reply" or "Put this line near the end".

Claude treats the replacement as your message (`asUser`). Other hooks see a plugin as sender, so hooks limited to typed prompts skip it. History can show your words twice, in the dropped and replacement prompts. The [`UserMessage` display hook](https://code.claude.com/docs/en/plugins/mods/reference#render-sites) shortens only the visible row. The stored message includes recognized text, layout and notes. Apps that draw their own transcript can show all of it.

### Layout hints

When cheapturn returns text positions and the image size is available, Claude also gets [layout hints](https://docs.cheapturn.app/claude-code/#layout-hints-and-when-to-use-pixels). Here's an example.

```text
[Image #1 layout, from OCR line boxes in px (text only; pictures, rules and colour not seen)]
size 1200x600, centre x=600
1. line 1 "Centred Headline Here": x 405-800, y 80-115; margins L405 R400; centre +3 (0%); centred
2. line 2 "A shifted dek sits left": x 118-442, y 240-264; margins L118 R758; centre -320 (-27%); left
columns: 1 (x 118-800)
[end of Image #1 layout]
```

Size comes from the result, the PNG, GIF, JPEG or WebP header, or `sips`. Lines that overlap horizontally and sit within 1.5 line heights above or below join a block. The first line is the topmost, then leftmost. Up to 10 blocks show margins, offsets and alignment guesses. Each snippet uses up to 24 characters from the first line only if that line appears in the redacted text.

`centred` means within 2% of the image width from center, with at least 4 px tolerance. Lines sharing a left edge with a ragged right can count as `left`, including cells in a table column. Stacked blocks alone don't make separate columns.

### Files and ledger

The paste plugin makes no network requests. It creates a private folder under `$TMPDIR` (`mktemp -d`, 0700) and files with permissions 0600 before writing bytes. It passes all images together as arguments without shell expansion. `/usr/bin/lockf` limits this plugin to one run at a time across sessions. It removes the temporary folder after reading, subject to the 330 s ticket delay. Cheapturn stores masked copies separately.

| File | Purpose |
| --- | --- |
| `~/.config/cheapshot/paste-mode` | Your level |
| `~/.config/cheapshot/notice` | Your notice setting |
| `~/.config/cheapshot/redaction-rules.json` | Extra rules for pastes, alongside all built-in rules. See [custom rules for files read by path](https://docs.cheapturn.app/claude-code/#custom-rules). |
| `~/.config/cheapshot/notice-seen/<session id>` | Empty file recording the first notice |
| `~/.config/cheapshot/paste-unlock` | Level 04 unlock time and session |

Text reads require `redacted: true` in the JSON. The only exception is when the redaction switch explicitly reports off. Then the header, result and first-paste note warn you.

The ledger (`cheapturn --ledger`) records each initial OCR run with `--via auto_ocr`. An older program rejecting that option blocks the prompt. Empty-read retries use `--no-ledger`. Warm-ups add no entry. **At level 00 a paste of photos sent as originals can still count as a saving.**

## Develop

Validate from the repository root.

```sh
claude plugin validate paste-plugin
```

Run the plugin tests there too.

```sh
claude plugin test paste-plugin
```

| Path | Purpose |
| --- | --- |
| `.claude-plugin/plugin.json` | Manifest |
| `hooks/hooks.json` | Names the hooks module |
| `hooks/register.ts` | Connects Claude Code, holds attachments on failure and shortens the displayed message |
| `hooks/core.ts` | Handles pastes with replaceable calls for tests |
| `tests/cheapshot-paste.test.ts` | Engine tests through the kit's `$` and core tests with a fake reader because the kit can't answer `$.prompt.media` |

For type checks, Claude Code writes `.claude-plugin/types/` (ignored by Git) on first load. Until then, use the `tsconfig.json` from your build's `claude-code.d.ts` header outside this folder.

## License

[MIT](../LICENSE).
