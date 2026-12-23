# cheapshot agy-proxy

A stdio pass-through in front of `agy acp`, the Agent Client Protocol (ACP) server in Google's Antigravity CLI. An ACP client (T3 Code, Orca native chat, Zed, JetBrains) that starts agy through it can take a pasted or dragged image, and agy gets cheapshot's redacted OCR text in its place. The image itself is never forwarded.

> **Status.** Hand-tested on macOS with agy 1.6.1 in T3 Code (2026-12-20) and Orca 1.4.317 native chat (2026-12-21). Zed and JetBrains are untested.

> **Beta.** Redaction is best-effort: an OCR misread or an unfamiliar format can leave a secret unmasked.

## What it changes

| Message | Change |
| --- | --- |
| `initialize` answer | `agentCapabilities.promptCapabilities.image` becomes `true`, so the client sends an image as an image block instead of a file path. `_meta.cheapshotProxy` is set to `cheapshot-agy-proxy/1`, which a launcher can check. The protocol version and everything else stay as agy sent them. |
| `session/prompt` | Each image in `params.prompt` is read by `cheapshot --json --session agy-proxy` and becomes one numbered text block of redacted text, in order. An image is an `image` block, a `resource` whose blob is an image (by MIME type, `uri` extension or the bytes' signature: PNG, JPEG, GIF, WebP, BMP, TIFF), or a `resource_link` to an image. A `file://` link is read by path if it is a regular file; any other link is refused. In a prompt that holds images, T3's generated `[Attached image "<name>" is saved at: <path>]` lines are removed, so agy gets no path to open. Inline bytes are staged in a private temp folder and deleted after the read. |
| A failed read | The whole prompt is answered with JSON-RPC error `1001`, `cheapshot: image not read, message not sent`, and nothing of it is forwarded. A failed read is a non-zero exit, output that is not JSON, or output that does not say `"redacted": true`. |
| After a converted prompt | The client gets one `session/update` holding a completed `tool_call` (`kind: "other"`) whose title is a counts-only line such as `cheapshot -80% (150→30 tok, 2 imgs), 2 secrets redacted`. It holds no OCR text, file names or redaction labels, and it is never sent to agy. |
| Redaction turned off | After a person runs [`cheapshot redaction off`](https://all-caps-dev.github.io/cheapshot/redaction/#turn-redaction-off), images still go only as text, but nothing in it is redacted. The text's header and the client's line both say so. Any other output without `"redacted": true` is still refused. |

Every other message passes through unchanged and in order. A run without the `acp` subcommand, or exactly `acp --help` or `acp -h`, runs the real agy directly. In a `--login` run (T3 sign-in) the proxy also forwards plain, non-JSON lines, so the typed sign-in code reaches agy; JSON lines are still checked.

Every client message, whatever its method, is checked at the one point it is written to agy. A message holding an image at any depth is blocked there and not sent: an object typed `image`, an image blob, a `resource_link` to an image, or a string starting `data:image/`. A blocked request gets error `1001`. An answer to an agent request goes to agy as that error, so agy does not wait on it. A notification is dropped, and a batch (a JSON array) is never forwarded.

Prompts stay in order behind one whose images are being read. Reading all of one prompt's images has a single 120 s deadline; past it, the prompt is rejected. A `session/cancel` for that session stops the read and the prompt is answered with `stopReason: "cancelled"`. Answers to agent requests, such as permission answers, skip the queue.

The error code is `1001` on purpose: ACP uses `-32000` for "authentication required", which clients show as a sign-in prompt.

## Setup

[Generate an `agy` launcher and connect T3 Code, Orca native chat, Zed or JetBrains](clients.md). The guide includes the limits and manual checks. **Send text first in each T3 thread** because its title request can send the first message's attachments outside this proxy.

The proxy always sends text. There is no `#pixels` here.

For a direct launch, use Node 22.18 or newer. The proxy runs as TypeScript with no build step or dependencies. Set `CHEAPSHOT_AGY_BIN` to the real agy binary. The client's arguments (`acp` and its flags) go through unchanged.

```sh
CHEAPSHOT_AGY_BIN=/path/to/real/agy agy-proxy/src/proxy.ts acp
```

| Variable | Meaning |
| --- | --- |
| `CHEAPSHOT_AGY_BIN` | The real agy binary. Required; the proxy exits 2 without it, or when it names the proxy itself. |
| `CHEAPSHOT_BIN` | The cheapshot binary. Default: `cheapshot` on `PATH`. |
| `CHEAPSHOT_AGY_PROXY_LOG` | A file that also gets the log lines. |

## Log

Log lines go to stderr, and to `CHEAPSHOT_AGY_PROXY_LOG` when set. They hold no paths, OCR text or ids.

```
cheapshot agy-proxy: cheapshot-agy-proxy/1 initialized
cheapshot agy-proxy: session/prompt: 2 image item(s) sent as redacted text; image items forwarded: 0; tokens saved: 90
```

`image items forwarded` is 0 by construction. `tokens saved` is the sum over the prompt's reads of `image_tokens - text_tokens` from cheapshot's JSON, with each read counted as 0 at least, the same formula the ledger uses. A rejected, blocked or cancelled prompt logs `nothing forwarded` with the same tail. Each read also lands in the ledger under the session `agy-proxy` (`cheapshot --ledger --by-session`).

## What it does not close

1. agy's own CLI, agy in Orca's terminal, and the Antigravity app: a paste or drag there is inline media and never crosses ACP.
2. Any launch that skips the proxy: the ACP Registry one-click entries in Zed and JetBrains, the VS Code extension, T3 with its binary path blank, and Orca chat with its default `agy` command.
3. T3's own thread-title call sends the first message's attachments outside this proxy. Start a thread with text before the first image.
4. PDF, audio and video pass unchanged. Old sessions saved with an image, browser-subagent screenshots and agy's own MCP tool results never cross the proxy.
5. Redaction is best-effort, and a cold read holds the connection for up to 45 s.
6. An image T3 sends only as a `saved at:` path line with no image block (a GIF, for example, which T3 does not send as a block) stays a path agy could open. The path line is removed only from a prompt that carries image blocks.

## Tests

```sh
cd agy-proxy && npm test
```

The tests use synthetic bytes, a fake `agy acp` and a fake cheapshot (`test/fake-bin/`). The proxy tests cover conversion, removal of T3's path line and rejection of a failed read. The launcher tests check an image prompt through the generated executable, a Node upgrade under it and refusal to generate it with a non-executable `--agy`.
