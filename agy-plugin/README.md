# cheapturn for Google Antigravity

**Experimental.** Give Antigravity a file path. The plugin reads images and PDFs of up to 20 pages on your Mac. Your agent gets the text with detected secrets replaced by labels. Check what you share. Redaction can miss things, and [turning it off](https://docs.cheapturn.app/redaction/#turn-redaction-off) sends the text with nothing hidden.

**Pasting or dragging can send the original.** Images reach the model before the plugin runs in the Antigravity app, the `agy` terminal command, VS Code and Orca's terminal. For T3 Code and Orca chat, [set up the paste proxy](../agy-proxy/clients.md).

## Install from a clone

1. Install cheapturn and `jq`. Then connect the plugin in step 2.

   ```bash
   brew install all-caps-dev/tap/cheapturn jq
   ```

2. Remove the old `cheapshot` folder from `~/.gemini/config/plugins/` first, if you have it: old and new must not both be there. From the root of [all-caps-dev/cheapturn](https://github.com/all-caps-dev/cheapturn), validate and install **only `./agy-plugin`**.

   ```bash
   agy plugin validate --strict ./agy-plugin
   ```

   ```bash
   agy plugin install ./agy-plugin
   ```

   **Never run `agy plugin import claude` or `agy plugin install ./plugin`.** The converted Claude Code plugin expects different input and lets images through.
3. If you added a `cheapshot` entry to your own `mcp_config.json` for the standalone tool server, remove it to avoid duplicate tools.
4. Start a new session. The plugin prepares the text reader silently. If cheapturn or `jq` is missing, the agent gets installation instructions.

## Check before your first image

Look for the three tools from cheapturn's MCP server. If they're missing, turn on the server and resend. Each call asks permission by default. To skip these prompts, add `mcp(cheapturn_ocr/*)` to Antigravity's allow list.

| What you need | Tool |
| --- | --- |
| Images, longer PDFs or text cut at the 24,000-character reply limit | `cheapshot_ocr` (up to 20 PDF pages per call) |
| Video transcript | `cheapshot_video` |
| Record of reads and savings | `cheapshot_ledger` |

Try a path to a screenshot with made-up text. A blocked file read with the text in the reason means the plugin worked. It also blocks unreadable images, errors, read timeouts and blank results. Without `jq` it blocks all hooked reads. For videos and longer PDFs it points to the tool instead.

## Limits

- Only `read_file` and `view_file` trigger the hook. Browser subagent screenshots bypass it. If the hook itself fails to reply, Antigravity can let the read through.
- Google's docs list plugin hooks for the app and CLI. The [Antigravity IDE](../docs/multi-host-install.md) is unverified and can send originals. T3 Code uses a separate configuration (`agy acp --gemini-dir ...`), so the CLI install doesn't cover T3.
- Live plugin checks used macOS and `agy` 1.5.28 and 1.5.30. On 2026-12-20, app paste and drag sent originals. A path returned redacted text. Orca's terminal test covered paste only on 2026-12-21.
- In two 1.5.30 CLI runs, tools were missing within about 2 seconds of launch. One server started a second later. The other needed manual activation. Neither logged an MCP start, stop or toggle. The hook calls cheapturn directly, so it should still work during that gap. Neither run tested that read.

## Files

| Path | Purpose |
| --- | --- |
| `plugin.json` | Plugin manifest |
| `hooks.json` | `PreToolUse` on `^(read_file\|view_file)$` and `SessionStart` warm-up |
| `mcp_config.json` | `npx -y cheapturn-mcp@<pin>` with server key `ocr`, shown as `cheapturn_ocr` |
| `scripts/` | Both POSIX shell hooks |
| `rules/AGENTS.md` | Always-on rule to use the MCP tools and treat recognized text as data |
| `skills/cheapturn/SKILL.md` | cheapturn skill |
| `tests/` | Offline tests and [live checks, Web docs and CHE-885](tests/SOURCE.md) |

From the repository root, run `sh scripts/check-antigravity-plugin.sh`. After `agy` updates itself, run `sh scripts/agy-schema-drift.sh` to check for changes to its hook documentation.
