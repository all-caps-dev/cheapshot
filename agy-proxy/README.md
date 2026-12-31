# Paste images into Antigravity with cheapturn

**Experimental.** [Connect T3 Code, Orca native chat, Zed or JetBrains](clients.md) through the cheapturn proxy. It sits between your app and Google's Antigravity command (`agy acp`). When you paste or drag an image, cheapturn reads it on your Mac. Antigravity gets the text with detected secrets replaced by labels. There's no `#pixels` option.

**Start every T3 thread with text only.** T3 can send the first message's attachments to its title model outside the proxy.

## What the proxy covers

| Where you send an image | What to expect |
| --- | --- |
| T3 Code or Orca native chat through the launcher | Paste and drag passed on macOS with `agy` 1.6.1 in T3 on 2026-12-20 and Orca 1.4.317 on 2026-12-21. |
| Zed or JetBrains with a custom launcher | Untested. One-click ACP Registry entries skip the proxy. |
| Antigravity app, CLI, Orca terminal or VS Code extension | Pastes and drags bypass the proxy. For file paths, see the [Antigravity plugin](../agy-plugin/README.md). |
| T3 with a blank binary path or Orca chat with its default `agy` command | Neither starts the proxy. |
| T3 sends only a `saved at:` line, as with a GIF | The agent keeps a path to the original. Convert to PNG before attaching. |
| PDFs, audio and video | Pass unchanged. Images in old sessions, browser subagent screenshots and Antigravity's own MCP tool results never cross the proxy. |

**Check what you share.** Text recognition (OCR) and redaction can miss secrets. If you run [`cheapturn redaction off`](https://docs.cheapturn.app/redaction/#turn-redaction-off), the agent gets text with nothing hidden. The text header and result line say so, though Orca hides the line.

A cold read can take up to 45 s. All images in a prompt share a 120 s limit. If a read fails or times out, the proxy rejects the **whole prompt** with `cheapturn: image not read, message not sent`.

## Run the proxy directly

For most apps, use the [launcher and manual checks](clients.md). To start the proxy yourself, run this from the repository root with Node 22.18+. It runs TypeScript without a build or dependencies.

```sh
CHEAPSHOT_AGY_BIN=/path/to/real/agy agy-proxy/src/proxy.ts acp
```

| Variable | What to set |
| --- | --- |
| `CHEAPSHOT_AGY_BIN` | Real `agy` executable. Missing or pointing to the proxy itself gives exit 2. |
| `CHEAPSHOT_BIN` | Optional cheapturn executable. Defaults to its second name, `cheapshot` on `PATH`. |
| `CHEAPSHOT_AGY_PROXY_LOG` | Optional file for a copy of the log. |

## Log

The proxy writes counts to standard error without paths, recognized text or IDs. A successful start and conversion look like this.

```text
cheapturn agy-proxy: cheapshot-agy-proxy/1 initialized
cheapturn agy-proxy: session/prompt: 2 image item(s) sent as redacted text; image items forwarded: 0; tokens saved: 90
```

`image items forwarded` stays at 0. The ledger and `tokens saved` add up `image_tokens - text_tokens` across reads. Negative results count as zero. Rejected, blocked and cancelled prompts log `nothing forwarded` with zero counts. Find reads under `agy-proxy` in `cheapturn --ledger --by-session`.

## Details

The proxy speaks Agent Client Protocol (ACP) over standard input and output. It passes arguments unchanged. Without `acp`, or with exactly `acp --help` or `acp -h`, it runs the real command directly.

| Message | What changes |
| --- | --- |
| `initialize` reply | `agentCapabilities.promptCapabilities.image` becomes `true` so clients can send image blocks. Launchers can check `_meta.cheapshotProxy` for `cheapshot-agy-proxy/1`. Everything else, including the protocol version, stays unchanged. |
| `session/prompt` | `cheapturn --json --session agy-proxy` replaces each image in `params.prompt` with a numbered text block in order. When the prompt includes an image block, the proxy removes T3's `[Attached image "<name>" is saved at: <path>]` lines. |
| Accepted conversion with request and session IDs | The client alone gets one `session/update` with a completed `tool_call` (`kind: "other"`). Its title shows counts like `cheapturn -80% (150→30 tok, 2 imgs), 2 secrets redacted`, without OCR text, file names or redaction labels. |

The proxy reads `image` blocks, `resource` blobs and `resource_link` images. It checks MIME types, file extensions and signatures including PNG, JPEG, GIF, WebP, BMP, TIFF, JPEG XL, ICO, HEIC, HEIF and AVIF. Inline bytes go in a private temporary folder removed after reading. Image links must point to regular local `file://` files.

The read fails on a nonzero exit, invalid JSON or a missing text field. An empty string becomes `(no text found)`. It requires `"redacted": true` unless you turned redaction off.

Before forwarding any client message, the proxy checks every level for remaining images, image blobs, image links and strings starting with `data:image/`. Blocked requests and answers get JSON-RPC error `1001`. ACP reserves `-32000` for sign-in. It drops blocked notifications, batches (JSON arrays) and non-JSON lines. Each batched request gets an error. T3 sign-in (`--login`) allows plain lines for the sign-in code and still checks JSON.

Other messages pass unchanged in order. Permission replies and other answers skip the queue. A matching `session/cancel` stops the read and returns `stopReason: "cancelled"`.

## Tests

Run from the repository root.

```sh
cd agy-proxy && npm test
```

Synthetic bytes and fake `agy acp` and cheapturn programs (`test/fake-bin/`) check conversion, T3 path removal and failed reads. Launcher tests cover an image prompt, a Node upgrade and refusal of a non-executable `--agy`.
