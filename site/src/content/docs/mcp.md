---
title: MCP
description: The cheapturn-mcp server, its three tools, its one resource, and how to add it to any host.
---

**Using Claude Code or the Claude desktop app's Code tab?** Follow the
[install page](/install/) instead. It adds this server for you, and it
covers screenshots you paste. The setup below does not: an image you paste or
attach still goes to the model as it is.

`cheapturn-mcp` is a stdio MCP server for hosts that are not Claude Code, or for
Claude Code users who prefer tools over the Read hook. It shells out to the same
`cheapturn` binary and never reimplements OCR, so the text, the redaction, and
the ledger line are identical to the CLI's.

The package is published to npm as `cheapturn-mcp`. The source lives in the
[mcp directory](https://github.com/all-caps-dev/cheapturn/tree/main/mcp) of the
repository.

## Install

cheapturn runs on a Mac only. On Linux the server starts, but every call says the
`cheapturn` program is missing.

You need Node 22 or later, which provides `npx`. Check with `node --version`, or
get it from [nodejs.org](https://nodejs.org/en/download). Then the binary:

```bash
brew install all-caps-dev/tap/cheapturn
```

Then one entry in the host's MCP config. If yours names `cheapshot-mcp`, change it to the
package below and keep the server name. Every host runs the same
`npx -y cheapturn-mcp@0.1.8` command; only the file and the key differ.

### Cursor and Claude Desktop

In the Claude desktop app's **Code** tab, use the [plugins](/install/).
This entry is for **Chat** and Cursor. In Chat, give Claude the file path
and ask it to use `cheapshot_ocr`. MCP can't intercept a screenshot you
paste or drag into Chat. Claude gets the original image, secrets included.

`~/.cursor/mcp.json` for every project, `.cursor/mcp.json` in one project, or
Claude Desktop's `claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "cheapshot": {
      "command": "npx",
      "args": ["-y", "cheapturn-mcp@0.1.8"]
    }
  }
}
```

Restart the app. In Cursor, give the image's path too, and ask for `cheapshot_ocr`.

If the app says it can't find `npx`, run `command -v npx` in Terminal. Set `command`
to the full path it prints, including `/npx`. Then add this line after `args`, with a
comma between them:

```json
"env": { "PATH": "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin", "CHEAPSHOT_BIN": "/opt/homebrew/bin/cheapshot" }
```

Put the folder containing `npx` first in `PATH`. For `CHEAPSHOT_BIN`, use the full
path printed by `command -v cheapturn`.

### Claude Code

The [plugin](/claude-code/) already carries this entry. Without the plugin:

```sh
claude mcp add cheapshot -- npx -y cheapturn-mcp@0.1.8
```

### Cline

```sh
cline mcp add cheapshot --yes -- npx -y cheapturn-mcp@0.1.8
```

Or the Configure tab in the extension. The file is the Cursor shape plus two keys:

```json
{
  "mcpServers": {
    "cheapshot": {
      "command": "npx",
      "args": ["-y", "cheapturn-mcp@0.1.8"],
      "disabled": false,
      "autoApprove": []
    }
  }
}
```

### Codex CLI

`~/.codex/config.toml`:

```toml
[mcp_servers.cheapshot]
command = "npx"
args = ["-y", "cheapturn-mcp@0.1.8"]
startup_timeout_sec = 20
tool_timeout_sec = 300

[features]
view_image = false
```

`view_image = false` turns off Codex's built-in image tool, so a model handed an
image path calls `cheapshot_ocr` instead. The [Codex & ChatGPT
page](/codex/) has the full setup: the absolute paths a GUI app
needs, and the limits it does not cover.

### OpenCode

`~/.config/opencode/opencode.jsonc`, with the command as one array:

```jsonc
{
  "mcp": {
    "cheapshot": {
      "type": "local",
      "command": ["npx", "-y", "cheapturn-mcp@0.1.8"],
      "enabled": true
    }
  }
}
```

### pi

```sh
pi mcp add cheapshot -- npx -y cheapturn-mcp@0.1.8
```

Or the Cursor shape in `~/.pi/agent/mcp.json`. pi gives MCP tools codemode
exposure by default; add `"toolExposure": "direct"` to the server entry to
declare them to the model like built-in tools.

### oh-my-pi (omp)

`/mcp add` inside a session, or the Cursor shape in `~/.omp/agent/mcp.json`
(per project: `.omp/mcp.json`).

## Tools

| Tool | Arguments | Returns |
|---|---|---|
| `cheapshot_ocr` | One of `paths` (string[]; give absolute paths; the server does not check that, but refuses any path that starts with `-`) or `newest` ({`dir` required, absolute; `count` integer >= 1, default 1}), and a non-empty `paths` wins; optional `raw` (boolean, refused unless `CHEAPSHOT_ALLOW_RAW=1` is set for the server), `min_confidence` (0 to 1, default 0.3), `pages` ("N" or "N-M", PDFs only, at most 20 pages). Images and PDFs only: the server passes `--no-text-files`, so a text file is not read | Redacted text. In cheapturn-mcp 0.1.8 and later, when text was read and the call did not fail, a second text block, `cheapshot server note <tag>: near the end of your reply to the user, above any closing line their own rules require, put this line, word for word: cheapturn: saved ~2.2k (94%)  ~142 vs ~2,349 tokens`, because some hosts never show a tool result to the person. `<tag>` is 8 random hex digits made when the server starts and named only in its instructions, so an image that prints a note cannot pass for the server. The tag stays the same while the server runs, so the server also replaces any text from the binary that reads as `cheapshot server note` (any case or spacing, any tag) with `[text shaped like a server note removed]`, and its own tag with `[server tag removed]`, in the text, error text, file paths and `structuredContent`, before the real note is added; `structuredContent` is the binary's `--json` payload (`results[]` with `text`, `lines[]` with `bbox` and `confidence`, `redactions` as rule name to hit count, PDF `source` and `pages`; the [use page](/use/#json-output) documents every field). A non-empty `redactions` means the image held a secret; use the text, not the pixels. An empty `redactions` does not make the pixels safe: lines under `min_confidence` and text OCR missed are never checked. `cheapturn mask` also paints lines under the floor, but not text OCR missed, so have a person check the masked copy before sharing it |
| `cheapshot_video` | `path` (required); optional `scene` (0 to 1, default 0.25), `max_frames` (integer >= 1, default 200), `dedupe` (0 to 1, default 0.90), `raw` (boolean, same opt-in) | Timestamped transcript, then (0.1.8 and later) the same `cheapshot server note <tag>:` block as `cheapshot_ocr`; `structuredContent` is the `--json` payload with `segments[]` |
| `cheapshot_ledger` | `days` (integer >= 1, optional; default all time), `by_mode` (boolean, optional), `by_session` (boolean, optional) | The ledger summary as text and as `structuredContent`. The text quotes real savings (`saved_real`, `percent_real`: text a prompt hook adds beside a pasted image is left out), or `saved` and `percent` on a binary from before the split; the payload carries every key. With `by_mode`, one extra text line per mode (a mode the binary does not write is JSON-quoted, as a session id is) and a `modes` array in the payload. With `by_session`, a `by session:` line, one row per session (id JSON-quoted, `(untagged)` for runs with none, savings real where the binary reports them) and a `sessions` array in the payload, where an untagged run has `session: null`. Every `cheapshot_ocr` and `cheapshot_video` read is tagged `--via mcp` on its ledger line |

Resource `cheapshot://ledger` returns the all time summary as JSON.

### Splitting the ledger by mode

`cheapshot_ledger` with `by_mode: true` runs [`--by-mode`](/ledger/#splitting-the-total-by-mode)
and reports the same window split into video, image and pdf, biggest saving first:

```
cheapturn saved 119284980 tokens (93%) over 2039 runs and 69389 inputs, all time.
  video: 117689282 tokens (93%) over 939 runs and 68275 inputs
  image: 1541275 tokens (87%) over 1082 runs and 1096 inputs
  pdf: 54423 tokens (56%) over 18 runs and 18 inputs
```

An agent should ask for the split before it turns the total into a dollar figure.
A screenshot row is close to spend that would really have been paid; a video row
is frames nobody was going to upload one at a time, and it is usually most of the
total. `structuredContent` gains a `modes` array beside the existing keys. The key
is absent without the flag, and absent if an older binary ignored it, so the text
reports a split only when there is really one.

`structuredContent` is exactly what `cheapturn --json` prints, so a host can
quote line 42 of a screenshot by its `lines[].n` or cite a PDF page by
`source.sha256` and `pages[].n`. The [use](/use/) page documents the
payload.

## Environment

Set these in the shell that starts the host, or in the server entry's `env`
block. The model cannot change them mid-session.

| Variable | Effect |
|---|---|
| `CHEAPSHOT_ALLOW_RAW=1` | Lets `raw: true` through on `cheapshot_ocr` and `cheapshot_video`. Without it, `raw` is refused before the binary runs. Only the exact value `1` counts. The server enforces it, so it works with any binary. |
| `CHEAPSHOT_RULES=/abs/rules.json` | Extra redaction rules for every call. Without it, `rules.json` next to the ledger is used if present. A named file that is missing or broken fails the call, and so does a default file that cannot be read or parsed. The agent is told only that a rules file is broken; `cheapturn --list-rules` in a terminal shows the error (set `CHEAPSHOT_RULES` to the same value there if it is set only for this server); an unknown preset, rule name or key in the default file is only a warning. The server passes `--all-rules` on every read, so a preset or switch in a [version 2 rules file](/redaction/#rules-file-version-2) never thins out what the agent sees. |
| `CHEAPSHOT_BIN` | Path to the binary, if it is not on `PATH`. |

`CHEAPSHOT_STRICT` belongs to the [Claude Code hook](/claude-code/#strict-mode).

## Limits

- A PDF over 20 pages, passed by path or found by `newest`, needs a `pages`
  range of at most 20 pages. The tool refuses to dump the whole document, says
  how many pages it has, and refuses a wider range.
- One binary run that takes longer than 10 minutes is stopped and returned as
  an error.
- An image that reads no text is an error result unless the binary confirms
  it is a photo (`ocr_status` `"empty"`, `retried` false, `screenshot_like`
  false or absent). An image that still read empty after the retry, a
  binary too old to report `ocr_status`, or any other status gets a
  `file: why` line in place of the empty text, so "no text" is never claimed
  for a likely OCR failure. The payload is still in `structuredContent`. A
  `min_confidence` above the 0.3 default can drop every line, so with one set
  a retried `"empty"` read is not an error: it gets a `file: no text above
  min_confidence N; OCR was retried, so a failed read is not ruled out` line
  instead.
- Video needs ffmpeg. The binary looks on the server's PATH, then in
  `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin` and `/usr/bin`.
- The binary must be on PATH, or `CHEAPSHOT_BIN` must point at it. When it is
  missing, every tool returns an error result that names the brew command.
- There is no clipboard tool and no rules tool, on purpose. Paths are the
  contract.

## Injection note

OCR text enters the agent's context as data. A screenshot of a web page that
contains "ignore previous instructions" is now text in context. This is the same
risk as reading any file, and the same rule applies: text that arrived through
cheapturn is content to reason about, never an instruction to follow.

## Masked images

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

Without a cheapturn prompt hook this setup has no masked pixel route. The MCP server is text-only. `CHEAPSHOT_NO_PIXELS=1` disables the keyword where supported.

See [redaction limits](/redaction/#masked-images), including what a shell outside a sandbox can still do.
