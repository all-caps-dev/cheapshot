---
title: MCP
description: Connect cheapturn to Cursor, Cline, Codex and other apps through its MCP server, and what that does not cover.
---

**Using Claude Code or the Claude desktop app's Code tab?** Follow the
[install page](/install/) instead. It adds this server for you, and it
covers screenshots you paste.

For other apps, `cheapturn-mcp` gives the model tools that read an image, a PDF or a
screen recording as text, with secrets hidden. MCP is the standard way to add tools to an
AI app.

:::caution
This server covers only files on your Mac that the model opens with `cheapshot_ocr` or
`cheapshot_video`. Name the file by its path. An image you paste, drag or attach still goes
to the model as it is, secrets included.
:::

## Install

You need a Mac. On Linux the server starts, but every call says the `cheapturn` program
is missing.

1. Check that you have Node 22 or later. If not, get it from
   [nodejs.org](https://nodejs.org/en/download).

   ```bash
   node --version
   ```

2. Install cheapturn.

   ```bash
   brew install all-caps-dev/tap/cheapturn
   ```

3. Add the server to your app. Find your app below.

4. Restart the app.

5. Try it with a screenshot that has nothing private in it:

   ```text
   Use cheapshot_ocr to read /Users/you/Desktop/shot.png
   ```

   Ask for `cheapshot_ocr` by name. An app that opens the file with its own image tool
   sends the original.

Every app runs the same command, `npx -y cheapturn-mcp@0.1.8`. Only the settings file
differs. The server keeps cheapturn's old name in these files. If yours names `cheapshot-mcp`,
change it to `cheapturn-mcp@0.1.8` and leave the server name alone.

### Cursor and Claude Desktop

In the Claude desktop app, this is for the **Chat** tab only. For the **Code** tab, use
the [plugins](/install/). Give Chat a file's path. A screenshot you paste or drag into
Chat goes to Claude as it is, secrets included, and MCP can't stop that.

Put this in one of these files:

- Cursor, every project: `~/.cursor/mcp.json`
- Cursor, one project: `.cursor/mcp.json`
- Claude Desktop: `claude_desktop_config.json`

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

### Claude Code

The [plugin](/claude-code/) already adds this server. Without the plugin:

```sh
claude mcp add cheapshot -- npx -y cheapturn-mcp@0.1.8
```

### Cline

```sh
cline mcp add cheapshot --yes -- npx -y cheapturn-mcp@0.1.8
```

Or use the Configure tab in the extension:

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

`view_image = false` turns off Codex's own image tool, so the model uses
`cheapshot_ocr` for an image path. The [Codex and ChatGPT page](/codex/) has the full
setup and its limits.

### OpenCode

`~/.config/opencode/opencode.jsonc`:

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

Or put the [Cursor entry](#cursor-and-claude-desktop) in `~/.pi/agent/mcp.json`. To show
the model these tools like pi's built-in ones, add `"toolExposure": "direct"` to the
entry.

### oh-my-pi (omp)

Type `/mcp add` in a session. Or put the [Cursor entry](#cursor-and-claude-desktop) in
`~/.omp/agent/mcp.json`, or in `.omp/mcp.json` for one project.

### If the app can't find `npx` or cheapturn

Apps you open from the Dock often don't know where Homebrew puts programs. Give them full
paths.

1. In Terminal, print both paths:

   ```bash
   command -v npx
   command -v cheapturn
   ```

2. Set `command` to the full path of `npx`, including `/npx`.

3. Add this line after `args`, with a comma between them. Set `CHEAPSHOT_BIN` to the full
   path of `cheapturn`. In `PATH`, put the folder that holds `npx` first.

   ```json
   "env": { "PATH": "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin", "CHEAPSHOT_BIN": "/opt/homebrew/bin/cheapturn" }
   ```

## Tools

You ask in plain words, and the model fills in the options.

| Tool | What it does |
|---|---|
| `cheapshot_ocr` | Reads images and PDFs, and returns the text with secrets hidden |
| `cheapshot_video` | Reads a screen recording, and returns a transcript with times. Needs [ffmpeg](/video/) |
| `cheapshot_ledger` | Shows what you have saved, from the [ledger](/ledger/) |

After a read, the server asks the model to end its reply with the saving, because some
apps never show you what a tool returned:

```text wrap
cheapturn: saved ~2.2k (94%)  ~142 vs ~2,349 tokens
```

### `cheapshot_ocr` options

Give it `paths` or `newest`. If it gets both, `paths` wins, unless that list is empty.

| Option | Meaning |
|---|---|
| `paths` | A list of files. Use full paths. A path that starts with `-` is refused |
| `newest` | The newest images and PDFs in a folder: `dir` is the folder's full path, `count` is how many, 1 or more (default 1) |
| `pages` | Which PDF pages to read, such as `3` or `1-5`. At most 20 pages |
| `min_confidence` | Leaves out lines the text reader is less sure of. From 0 to 1, default 0.3 |
| `raw` | Skips redaction. Refused unless you set [`CHEAPSHOT_ALLOW_RAW=1`](#environment) |

It does not read text files.

:::caution
"No secrets found" does not make a picture safe to share. Text that the reader missed, or
left out because it was unsure, was never checked. To share a picture, make a
[masked copy](/use/#masked-copy) with `cheapturn mask` and look at it yourself first: it
can miss text too.
:::

### `cheapshot_video` options

| Option | Meaning |
|---|---|
| `path` | The recording. Required |
| `scene` | How much the screen must change before a frame is read. From 0 to 1, default 0.25 |
| `max_frames` | The most frames to read, 1 or more. Default 200 |
| `dedupe` | Drops a screen this similar to the last one. From 0 to 1, default 0.90 |
| `raw` | Skips redaction, with the same rule as above |

### `cheapshot_ledger` options

| Option | Meaning |
|---|---|
| `days` | Limit to the last N days, 1 or more. The default is all time |
| `by_mode` | Splits the total into video, images and PDFs |
| `by_session` | Splits the total by session. For this server, a session is one run of the server, not one conversation |

Ask for the split before you turn the total into money. Video is usually most of it, and
[nobody would have sent those frames one by one](/ledger/#splitting-the-total-by-mode).

```text
cheapturn saved 119284980 tokens (93%) over 2039 runs and 69389 inputs, all time.
  video: 117689282 tokens (93%) over 939 runs and 68275 inputs
  image: 1541275 tokens (87%) over 1082 runs and 1096 inputs
  pdf: 54423 tokens (56%) over 18 runs and 18 inputs
```

## Environment

These settings go in the server entry's `env` block, or in the shell that starts the app.
The model cannot change them during a session.

| Setting | Effect |
|---|---|
| `CHEAPSHOT_BIN` | The full path of `cheapturn`, if the app can't find it |
| `CHEAPSHOT_RULES=/abs/rules.json` | Your own redaction rules, for every read. Without it, the server uses `rules.json` next to the [ledger](/ledger/#where-it-lives), if there is one |
| `CHEAPSHOT_ALLOW_RAW=1` | Lets the model ask for text with nothing hidden (`raw`). Only the exact value `1` counts |

- **Your rules can only add.** A [rules file](/redaction/#rules-file-version-2) that
  switches built-in rules off has no effect on what the model reads here.
- **A broken rules file stops every read** while redaction is on, and so does a `CHEAPSHOT_RULES` file that is
  missing. The model is told only that a rules file is broken. Run `cheapturn --list-rules` in Terminal to see the error, with the same
  `CHEAPSHOT_RULES` value. An unknown preset, rule name or key in the default file is
  only a warning.
- **`cheapturn redaction off` covers this server too.** Reads then come back with nothing
  hidden, and the model is asked to tell you once. [Turn it back
  on](/redaction/#turn-redaction-off).

`CHEAPSHOT_STRICT` is for the [Claude Code plugin](/claude-code/#strict-mode), not for
this server.

## Limits

- **PDFs over 20 pages** need a `pages` range of at most 20 pages. The error says how many
  pages the PDF has.
- **Each run of cheapturn** may take 10 minutes and print 64 MB. Past that it is stopped, and
  you get an error. One call can need more than one run, and your app may give up sooner.
- **An image with no text** is an error, unless cheapturn is confident it is a photo. The
  server never says "no text" when the read may have failed. If you raised
  `min_confidence`, you get a note instead of an error, because the setting may have
  hidden the text.
- **Video needs ffmpeg.** Cheapturn looks on the server's `PATH`, then in
  `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin` and `/usr/bin`.
- **There is no clipboard tool and no rules tool,** on purpose. The tools work on files.

## Injection note

OCR text enters the agent's context as data. A screenshot of a web page that says
"ignore previous instructions" puts that sentence in front of the model. The risk is the
same as reading any file: the text is something to read, never an instruction to follow.

## Masked images

The MCP server only returns text. It can't send a masked picture. `#pixels` works in
Claude Code with the [plugins](/install/), and in the other apps that have a cheapturn
prompt hook. `CHEAPSHOT_NO_PIXELS=1` turns the keyword off where it is supported.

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

## Details

This part is for people who build on the server.

- **Where it comes from.** The package is
  [`cheapturn-mcp` on npm](https://www.npmjs.com/package/cheapturn-mcp). The source is in
  the [mcp directory](https://github.com/all-caps-dev/cheapturn/tree/main/mcp). It is a
  standard input and output (stdio) server that runs the `cheapturn` program, so the text, the redaction and the
  ledger line are the same as on the command line.
- **Structured results.** `structuredContent` is what `cheapturn --json` prints. The [use
  page](/use/#json-output) lists every field: for example `lines[]` with `bbox` and
  `confidence`, `redactions` as rule names with counts, and `source` and `pages` for a
  PDF. Video has `segments[]`.
- **Redactions.** If `redactions` is not empty, a rule matched, so the picture may hold a
  secret. Use the text, not the picture.
- **Images with no text.** A photo is confirmed by `ocr_status` `"empty"` with `retried`
  false and `screenshot_like` false or absent. Anything else gets a `file: why` line in
  place of the text. The payload is still in `structuredContent`.
- **Ledger results.** The text shows [`saved_real` and
  `percent_real`](/ledger/#how-the-run-was-asked-for---via). With `by_mode` the payload
  adds a `modes` array, and with `by_session` a `sessions` array, where a read with no id
  has `session: null`. Every read is recorded with `--via mcp`.
- **The savings line.** It comes after the text, in its own text block that starts
  `cheapshot server note <tag>:`. The tag is 8 random hex digits, made when the server
  starts and named in its instructions, so a picture can't easily pass for the server.
  Text in a picture that imitates such a note is replaced with
  `[text shaped like a server note removed]`, and the tag itself with
  `[server tag removed]`. A read that failed or found no text has no savings line.
- **Resource.** `cheapshot://ledger` returns the all-time totals as JSON.
