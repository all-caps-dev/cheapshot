---
title: Codex & ChatGPT
description: The config for Codex CLI and the ChatGPT desktop app, the image setting that keeps pixels out, and the limits it does not cover.
---

`cheapshot-mcp` is a stdio MCP server. Codex CLI and the ChatGPT desktop app can
run it, and a model in either one can hand an image path to `cheapshot_ocr`
instead of reading the pixels itself. The config below adds the server and turns
Codex's own image reading off.

## Limits

These are the paths cheapshot does not catch. A tool only ever sees a path, so
anything that arrives as an attachment is pixels by the time it reaches the
model.

- An image you drag or paste into the chat, in the Codex CLI, the ChatGPT app or
  Codex in T3 Code. It goes to the model as-is and skips cheapshot, even when the
  model then runs `cheapshot_ocr` on the saved copy (CHE-878). For a sensitive
  image, give the agent the file path instead, or run
  `cheapshot --clipboard --clipboard-out` and paste the redacted text.
- `codex -i` (the `--image` flag), which attaches an image to a prompt the same
  way.
- Drag and drop into the ChatGPT desktop app, or an image attached in the IDE
  extension, which arrives as pixels the same way.
- Image blocks returned by another MCP server. `view_image = false` turns off
  Codex's own image tool, not what other tools send back.
- Codex cloud tasks and the ChatGPT app's regular (cloud) chat. They run on
  OpenAI's machines, which have no cheapshot binary and no local files, so an
  image is read there, not here.
- One-shot grants live in the private `grants` folder under the cheapshot home, and
  the checked copy that `view_image` is pointed at is made there too (`grants/view.*`),
  so a sandboxed agent cannot change it after the hash check. The stripped copy that
  `cheapshot allow` makes is in `grants/allowed/` on newer builds and in
  `$TMPDIR/cheapshot-allowed/` on older ones; the hook deletes it from either once the
  grant is spent. Other processes running as the same user can still reach it; a change
  to it before the check fails the hash and spends the grant (CHE-847).
- macOS privacy prompts. The first read of a folder such as Desktop or Documents
  can bring a system prompt for the app that started the server. Approve it for
  Codex or ChatGPT, or point `newest` at a folder the app can already read. A
  denied prompt comes back as a tool error that names the path.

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
args = ["-y", "cheapshot-mcp@0.1.7"]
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
- A hook on image reads is only a convenience on top of it: Codex
  does not run a hook it does not trust (some versions skip it without
  saying so), and a plugin update untrusts it again. The setting above still
  holds when that happens.

The binary has to be installed for the server to work:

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
args = ["-y", "cheapshot-mcp@0.1.7"]
env = { PATH = "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin", CHEAPSHOT_BIN = "/opt/homebrew/bin/cheapshot" }
startup_timeout_sec = 20
tool_timeout_sec = 300

[features]
view_image = false
```

On an Intel Mac use `/usr/local/bin` in all three places. `CHEAPSHOT_BIN` is the
server's own variable for the binary's location; the [MCP
page](/cheapshot/mcp/#environment) has the rest.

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
redaction limits and the `mask` step.

## Plugin

The repository is also a Codex plugin marketplace. The plugin bundles the MCP
server, a skill and a hook on `view_image`:

```bash
codex plugin marketplace add all-caps-dev/cheapshot
```

```bash
codex plugin add cheapshot@all-caps-dev
```

Codex asks you to trust the hook the next time it starts, and again after any
update to the plugin. Until you do, the hook does not run: depending on the
Codex version, `view_image` then either goes ahead without it or is blocked.

If `view_image` fails with "Tool call blocked by PreToolUse hook: PreToolUse
hook failed" right after you install or update the plugin, check `/hooks`
before you look for a bug: seen with Codex 0.177.4, where the updated hook had
not been trusted yet. Trust the cheapshot `PreToolUse` hook there and start a
new session. The hook did not run, so a `cheapshot allow` entry made before
was not spent and still works while it lasts. Do not count on an untrusted
hook blocking: other Codex versions skip it, and `view_image = false` (below)
is what holds then.

- When a model calls `view_image` on an image, the hook reads it with cheapshot
  and blocks the call. The block reason carries the redacted text and a savings
  line, so the model gets the words, not the pixels.
- Every failure blocks: a missing binary, a timeout, a file that is not an
  image. A `.pdf` is pointed at `cheapshot_ocr`.
- The hook runs the binary named by `CHEAPSHOT_BIN` when it is set (an
  absolute path), else the first `cheapshot` on the PATH Codex was started
  with that is 0.6.0 or later. An older copy earlier on that PATH (a hand-built
  binary in `~/bin`, say) is skipped; if only old copies are found, the call is
  blocked with "update cheapshot". Apps such as T3 Code and the ChatGPT desktop
  app pass their own PATH, which is not always your terminal's: to pin the
  binary, set `CHEAPSHOT_BIN=/opt/homebrew/bin/cheapshot` where the app starts.
- To let the model see one image, run `cheapshot allow <path>` in a terminal,
  or `cheapshot mask <path>` for a copy with the secrets painted black. The next
  `view_image` of that file is let through once, on a fresh checked copy.

Keep `view_image = false` in `config.toml` with the plugin installed: an
untrusted hook does not run, and the setting is what holds then. The plugin's
`view_image` hook only matters in a session started with
`codex --enable view_image`.

## Approval

All three tools are marked read-only (`readOnlyHint`) in cheapshot-mcp 0.1.6;
`cheapshot_ocr` and `cheapshot_video` still append a line to the
[ledger](/cheapshot/ledger/) when they run. In Codex's default `auto` approval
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

Checked against Codex rust-v0.175.0 source on 2026-12-09. Run in Codex CLI
0.175.0 on 2026-12-10: the config route (`cheapshot_ocr` with no approval
prompt) and the plugin hook. The IDE extension and the ChatGPT desktop app have
not been run yet.
