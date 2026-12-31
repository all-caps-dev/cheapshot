---
title: Codex & ChatGPT
description: The config for Codex CLI and the ChatGPT desktop app, the image setting that keeps pixels out, and the limits it does not cover.
---

For Claude Code or the Claude desktop app, use the [install
page](/install/). This page is for Codex CLI and the ChatGPT desktop app.

`cheapshot-mcp` is a stdio MCP server. Codex CLI and the ChatGPT desktop app can
run it, and a model in either one can hand an image path to `cheapshot_ocr`
instead of reading the pixels itself. The config below adds the server and turns
Codex's own image reading off.

To block native image attachments and automatically read image paths in prompts,
install the [managed Codex image guard](/codex-image-guard/).
It includes the same `view_image` hook as the plugin. To turn pasted and dragged
images into redacted text in the ChatGPT desktop app, start it through
[codex-proxy](https://github.com/all-caps-dev/cheapshot/blob/main/codex-proxy/desktop.md).
[Supported apps](/install/#codex-and-chatgpt) shows what each setup does.

## Limits

Neither the MCP server nor the plugin sees an attachment before submission.
These routes can still send pixels with the MCP or plugin setup alone.

- A screenshot pasted into the chat. Codex sends it as an image before any tool
  runs, so give it a path instead. Or run `cheapshot --clipboard` and paste the
  text it prints.
- `codex -i` (the `--image` flag), which attaches an image to a prompt the same
  way.
- Drag and drop into the ChatGPT desktop app, or an image attached in the IDE
  extension, which arrives as pixels the same way.
- Image blocks returned by another MCP server. `view_image = false` turns off
  Codex's own image tool, not what other tools send back.
- Codex cloud tasks and the ChatGPT app's regular (cloud) chat. They run on
  OpenAI's machines, which have no cheapshot binary and no local files, so an
  image is read there, not here.
- macOS privacy prompts. The first read of a folder such as Desktop or Documents
  can bring a system prompt for the app that started the server. Approve it for
  Codex or ChatGPT, or point `newest` at a folder the app can already read. A
  denied prompt comes back as a tool error that names the path.

When an app hands Codex an image, Codex keeps the original in its session file on
your Mac, even if the model never gets it.

## Config

Codex CLI, the IDE extension (`openai.chatgpt`) and the ChatGPT desktop app's
local mode all read the same `~/.codex/config.toml`, `~/.codex/AGENTS.md` and
`~/.agents/skills`. In the ChatGPT desktop app, Settings > MCP servers > Add
server (STDIO) adds the `[mcp_servers.cheapshot]` table only: add the two
timeouts and the `[features]` lines below to the file by hand.
`~/.codex/config.toml`:

```toml
[mcp_servers.cheapshot]
command = "npx"
args = ["-y", "cheapshot-mcp@0.1.8"]
startup_timeout_sec = 20
tool_timeout_sec = 300

[features]
view_image = false
```

- `startup_timeout_sec = 20` leaves time for `npx` to fetch the package on the
  first run.
- `tool_timeout_sec = 300` covers a video or a PDF read. The server stops one
  binary run of its own at 10 minutes, longer than this, so the host cuts the
  call first.
- `view_image = false` turns off Codex's built-in image tool, the route by which
  a model reads an image file as pixels. With it a model handed a path calls
  `cheapshot_ocr` and gets redacted text. It does not cover the paths under
  Limits above.
- If your `config.toml` already has a `[features]` table, put
  `view_image = false` under that header instead: TOML refuses a second
  `[features]` table and Codex will not start.
- Codex can skip a plugin hook it does not trust. An update can require fresh
  trust. The setting above still holds when that happens.

You need Node 22 or later, which provides `npx`. Check with `node --version`, or
get it from [nodejs.org](https://nodejs.org/en/download). The
binary has to be installed too:

```bash
brew install all-caps-dev/tap/cheapshot
```

The server returns a tool error that names the brew command when it cannot find
it.

## GUI apps with a thin PATH

The ChatGPT desktop app and IDE extensions start the server with a PATH that
does not include Homebrew's bin folder, so a bare `npx` or `cheapshot` is not
found. Name `npx` by absolute path and give the server a PATH that holds
Homebrew's bin folder: `npx` starts with `#!/usr/bin/env node`, so it needs
`node` on that PATH too. On Apple silicon:

```toml
[mcp_servers.cheapshot]
command = "/opt/homebrew/bin/npx"
args = ["-y", "cheapshot-mcp@0.1.8"]
env = { PATH = "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin", CHEAPSHOT_BIN = "/opt/homebrew/bin/cheapshot" }
startup_timeout_sec = 20
tool_timeout_sec = 300

[features]
view_image = false
```

In Terminal, run `command -v npx`. Set `command` to the full path it prints,
including `/npx`. Put the folder containing `npx` first in `PATH`. With the macOS
installer (.pkg), the command is `/usr/local/bin/npx`. For `CHEAPSHOT_BIN`, use the
full path printed by `command -v cheapshot`. See [MCP settings](/mcp/#environment).

## Tell Codex to use it

Codex reads `AGENTS.md` from the project and from `~/.codex/AGENTS.md`. Add:

```markdown
## Images

When you need the words in a screenshot, an image or a PDF, call `cheapshot_ocr`
with absolute paths instead of reading the file as an image. For a screen
recording, call `cheapshot_video`. Both return redacted text. Never run the
`cheapshot` binary in your sandboxed shell: the MCP tools are the route. A person
pasting an image into the chat still sends pixels; ask for the path instead.
```

The other route is a skill folder. Skills live at
`~/.agents/skills/<name>/SKILL.md` for the user, or `.agents/skills` in the
repository, and Codex picks one by its description or when you name it, as
`$cheapshot`. The text to put there is the skill in the repository at
`plugin/skills/cheapshot/SKILL.md`, which already carries the tool rules, the
redaction limits and the Claude Code keyword. The Codex plugin has its own skill.

## Plugin

Use this option on its own, without the managed guard or a second copy of
the MCP server. The plugin bundles the MCP server, a skill and a hook on
`view_image`. Install cheapshot and jq first.

```bash
codex plugin marketplace add all-caps-dev/cheapshot
```

```bash
codex plugin add cheapshot@all-caps-dev
```

Trust the cheapshot `PreToolUse` hook in `/hooks` and start a new session.
Check trust again after an update, especially if Codex reports “PreToolUse
hook failed”. Depending on the version, an untrusted hook may be skipped
or the call may be blocked. Keep `view_image = false` by default. Only
enable it for a session that needs the tool, with `codex --enable view_image`.

- When the model calls `view_image`, the hook denies the call and returns
  redacted text and a savings line in the reason. Failures and timeouts
  block the call. Use `cheapshot_ocr` for PDFs.
- Set `CHEAPSHOT_BIN` to an absolute executable path to pin the binary.
  Otherwise the hook searches absolute PATH entries and skips versions
  it recognizes as older than 0.6.0. Desktop apps can have a different PATH.
- To share one checked copy with an image-capable model, run
  `cheapshot allow <path>` in your terminal. For a masked copy, run
  `cheapshot mask <path>` and use the masked path it prints. The hook checks
  the copy's hash against a one-use grant valid for five minutes.
  Codex plugin 0.1.1 needs cheapshot 0.7.3 or later for both commands and
  ignores a grant written by an older version. Keep the
  private `grants` folder outside writable sandbox roots. Other processes
  running as you can still change its contents.

## Approval

All three tools are marked read-only (`readOnlyHint`) since cheapshot-mcp 0.1.6;
`cheapshot_ocr` and `cheapshot_video` still append a line to the
[ledger](/ledger/) when they run. In Codex's default `auto` approval
mode a tool with `readOnlyHint` needs no approval, so there is no approval
setting to add. Do not set `default_tools_approval_mode = "approve"`: it would
skip the prompt for every tool on the server, raw reads included.

The server runs outside Codex's sandbox. An auto-approved call can read any
image or PDF your user account can read, `newest.dir` scans included, even where
the sandbox's read policy would stop a shell command. Redaction still applies to
what comes back. To see and approve each call, add
`default_tools_approval_mode = "prompt"` to the `[mcp_servers.cheapshot]`
table.

With `CHEAPSHOT_ALLOW_RAW=1` set (in the `env` table, say), `cheapshot_ocr` and
`cheapshot_video` carry no annotations, so under the default `auto` mode Codex
asks before each call. Raw output skips redaction, and that prompt is where you
can refuse it. An approval mode that skips prompts, or a session that runs with
approvals turned off, skips this one too. Leave the variable unset unless you
need raw text.

The MCP configuration and plugin hook were tried in Codex CLI 0.175.0 on
2026-12-10. Verify the IDE extension and desktop app separately.

## Masked images

> **Would `#pixels` show secrets?** Mostly no. `#pixels` sends a masked copy: every secret its rules catch in the image is covered with a black box before the model sees it. All of this is with redaction on: after [`cheapshot redaction off`](/redaction/#turn-redaction-off), nothing in the copy is covered.
>
> What can still show:
> 1. Text Vision didn't read: tiny, blurry, rotated or low-contrast text, or handwriting.
> 2. Secrets that aren't text: QR codes, barcodes, a face or a signature.
> 3. Text the redaction rules don't treat as a secret: a password with no recognizable shape and no label next to it.
>
> What the plugin won't do:
> - The original image never goes out with `#pixels`; only the masked copy does.
> - `#pixels raw` does not send the original on its own. The plugin releases raw pixels only for an approval cheapshot recorded: `cheapshot allow` run in a terminal.
> - With tickets, a masked copy goes out only after `#pixels` was typed or `cheapshot mask` was run in a terminal.
>
> These are limits on the plugin, not a sandbox. They do not hold for an agent that can run any command as you, change files outside your project without asking, or send prompts into your session and read the replies.

The keyword above applies to Claude Code. Codex uses the explicit one-shot grants in the plugin section. The MCP server returns text.

See [redaction limits](/redaction/#masked-images), including what a shell outside a sandbox can still do.
