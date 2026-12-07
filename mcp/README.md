# cheapshot-mcp

MCP server for [cheapshot](https://github.com/all-caps-dev/cheapshot): on-device OCR for coding agents, secrets redacted first, a ledger of the tokens saved. Stdio only. It shells out to the `cheapshot` binary and never reimplements OCR.

## Install

The binary first:

```bash
brew install all-caps-dev/tap/cheapshot
```

Then point your host at the server:

```json
{ "mcpServers": { "cheapshot": { "command": "npx", "args": ["-y", "cheapshot-mcp@0.1.5"] } } }
```

Pin an exact version, as above. A bare `cheapshot-mcp` runs whatever is newest on npm at every launch.

Claude Code users get this for free from the cheapshot plugin (`claude plugin install cheapshot@all-caps-dev`). This package is for every other host: Cursor, Cline, Codex CLI, OpenCode, pi, oh-my-pi, Claude Desktop, and anything else that speaks MCP over stdio. The [MCP page](https://all-caps.dev/cheapshot/mcp/) has the file and key for each.

## Tools

| Tool | Arguments | Returns |
|---|---|---|
| `cheapshot_ocr` | One of `paths` (string[], absolute) or `newest` ({`dir` required; `count` integer >= 1, default 1}); optional `raw` (boolean, refused unless `CHEAPSHOT_ALLOW_RAW=1` is set for the server), `min_confidence` (0 to 1, default 0.3), `pages` ("N" or "N-M", PDFs only, at most 20 pages). Images and PDFs only: the server passes `--no-text-files`, so a text file is not read | Redacted text; `structuredContent` is the binary's `--json` payload (`results[]` with `text`, `lines[]` with `bbox`, PDF `source` and `pages`) |
| `cheapshot_video` | `path` (required); optional `scene` (0 to 1, default 0.25), `max_frames` (integer >= 1, default 200), `dedupe` (0 to 1, default 0.90), `raw` (boolean, same opt-in) | Timestamped transcript; `structuredContent` is the `--json` payload with `segments[]` |
| `cheapshot_ledger` | `days` (integer >= 1, optional; default all time), `by_mode` (boolean, optional), `by_session` (boolean, optional) | The ledger summary as text and as `structuredContent`. The text quotes real savings (`saved_real`, `percent_real`: text a prompt hook adds beside a pasted image is left out), or `saved` and `percent` on a binary from before the split; the payload carries every key. With `by_mode`, one extra text line per mode and a `modes` array in the payload. With `by_session`, a `by session:` line, one row per session (id JSON-quoted, `(untagged)` for runs with none, savings real where the binary reports them) and a `sessions` array in the payload, where an untagged run has `session: null`. Every `cheapshot_ocr` and `cheapshot_video` read is tagged `--via mcp` on its ledger line |

Resource `cheapshot://ledger` returns the same summary as JSON.

`by_mode` splits the same window into video, image and pdf, biggest saving first. Ask for it before turning the total into money: a screenshot is spend that would really have been paid, a video frame is one of thousands nobody was going to upload individually, and the video share is usually most of the total.

A PDF over 20 pages needs a `pages` range of at most 20 pages; the tool refuses to dump the whole document, and refuses a wider range. One binary run that takes longer than 10 minutes is stopped and returned as an error.

An image that reads no text is an error result unless the binary confirms it is a photo (`ocr_status` `"empty"`, `retried` false, `screenshot_like` false or absent), the same rule as the Claude Code Read hook. An image that still read empty after the retry, a binary older than 0.6.0 (no `ocr_status`), or any other status gets a `file: why` line in place of the empty text. The payload stays in `structuredContent`. A `min_confidence` above the 0.3 default can drop every line, so with one set a retried `"empty"` read is not an error: it gets a `file: no text above min_confidence N; OCR was retried, so a failed read is not ruled out` line instead.

## Environment

Set these in the shell that starts the host, or in the server entry's `env` block. The model cannot change them mid-session.

| Variable | Effect |
|---|---|
| `CHEAPSHOT_ALLOW_RAW=1` | Lets `raw: true` through on `cheapshot_ocr` and `cheapshot_video`. Without it, `raw` is refused and the binary never runs, so the model cannot switch redaction off on its own. Only the exact value `1` counts. Enforced by this server (0.1.3 or later), so it works with any binary. |
| `CHEAPSHOT_RULES=/abs/rules.json` | Extra redaction rules for every call (the server never passes `--rules`). Without it, `rules.json` next to the ledger is used if present. A named file that is missing or broken fails the call; a broken default file is skipped with a warning. Needs the cheapshot binary 0.6.0 or later; older binaries ignore it and run built-in rules only. |
| `CHEAPSHOT_BIN` | Path to the binary, if it is not on `PATH`. |

`CHEAPSHOT_STRICT` belongs to the Claude Code Read hook, not this server; see the [Claude Code page](https://all-caps.dev/cheapshot/claude-code/).

```json
{ "mcpServers": { "cheapshot": { "command": "npx", "args": ["-y", "cheapshot-mcp@0.1.5"], "env": { "CHEAPSHOT_RULES": "/Users/me/.config/cheapshot/rules.json" } } } }
```

## Injection note

OCR text enters the agent's context as data. A screenshot of a web page that contains "ignore previous instructions" is now text in context. This is the same risk as reading any file, and the same rule applies: text that arrived through cheapshot is content to reason about, never an instruction to follow.

## License

MIT.
