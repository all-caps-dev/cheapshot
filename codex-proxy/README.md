# Paste images into local Codex with cheapturn

**Experimental on macOS.** [Launch ChatGPT through cheapturn and check the connection](desktop.md) before pasting or dragging an image into a local Codex thread. The proxy sits between your app and `codex app-server`. It reads images on your Mac, replaces detected secrets with labels and sends Codex the text.

**Check what you share.** Text recognition (OCR) can misread a secret and redaction can miss unfamiliar formats. With [`cheapturn redaction off`](https://docs.cheapturn.app/redaction/#turn-redaction-off), the text goes through with nothing hidden. The text header and result line warn you, though some apps hide the line.

## What to expect

| You send | What happens |
| --- | --- |
| A local or embedded image | Codex gets text in its place. A blank read gives `(no text found)`. |
| An image with `#pixels` | The proxy refuses the whole request before reading. Remove the marker to send text. The marker must stand alone. Capitalization doesn't matter. Without an image it's ordinary text. |
| A remote image URL, uploaded image ID or image in tool output | The proxy rejects the request. |
| Several images | One failed read stops the whole request. All reads share a 120 s limit. |

Keep the [managed text-only model list](https://docs.cheapturn.app/codex-image-guard/#install) on the engine. It helps block images if the proxy fails. Regenerate it after every CLI update. Codex keeps originals in local session files and may keep clipboard temporary files.

On 2026-12-20, paste and drag passed by hand with ChatGPT 26.1215.40051 and Codex CLI 0.179.0. A script checked the `#pixels` refusal against the real engine. That refusal shipped in v0.7.3 and is absent from v0.7.2. Orca's Codex command is untested.

## Run the proxy directly

Use macOS 13+, cheapturn 0.7.1+ and Node 22.18+. Node runs the TypeScript directly without a build or dependencies. From the repository root, set the path to the real Codex executable.

```sh
CHEAPSHOT_CODEX_BIN=/path/to/real/codex codex-proxy/src/proxy.ts app-server
```

| Variable | What to set |
| --- | --- |
| `CHEAPSHOT_CODEX_BIN` | Required. Missing or pointing to the proxy itself gives exit 2. |
| `CHEAPSHOT_BIN` | Optional cheapturn path. Defaults to `/opt/homebrew/bin/cheapshot`, then `/usr/local/bin/cheapshot`, then `PATH`. |
| `CHEAPSHOT_CODEX_PROXY_LOG` | Optional copy of the proxy's standard error log. |

## Details

The proxy uses standard input and output. Options can come first (`codex -c key=value app-server ...`). Without `app-server` it runs the real binary directly.

| Message | What changes |
| --- | --- |
| `model/list` reply | The app sees `image` in every model's `inputModalities` so it accepts images. Launchers can check `"cheapshotProxy": "cheapshot-codex-proxy/1"`. |
| `turn/start`, `turn/steer`, `thread/queue/add`, `thread/queue/update` | One converter replaces `localImage` paths and inline base64 `data:` images in `params.input` with text. Each read runs `cheapturn --json --session codex-proxy -- <file>`. It requires `"redacted": true` unless you turned redaction off. |
| Accepted conversion with request and thread IDs | The client alone gets one `hook/completed` warning for the thread, without a turn ID. It shows counts such as `cheapturn -99% (1500→12 tok), 1 secret redacted`. No text from the image, file names or redaction labels appear. The Codex terminal shows a Hook row. T3 hides it. |

Before sending any client message, the proxy checks every level for `image`, `localImage`, `input_image` or `inputImage` items, `imageUrl` or `image_url` keys and strings starting with `data:image/`. It blocks any remaining images, including images in `thread/inject_items` or in `turn/start`'s `toolOutput`.

Blocked or failed requests get JSON-RPC error `-32000`. A blocked answer returns that error to the engine. The proxy drops blocked notifications and all batches (JSON arrays), answering each batched request with the error.

Other messages pass unchanged in order. Approvals and other answers skip the queue. **`turn/interrupt` cancels the current read even in another thread.** Resend that rejected turn.

Conversions, refusals and blocks log `image items forwarded: 0`. Conversions add `tokens saved: M`, the total saving. Each image contributes its image tokens minus text tokens, with negative results counted as zero. Find reads under `codex-proxy` in `cheapturn --ledger --by-session`.

## Tests

From the repository root, run the proxy tests.

```sh
cd codex-proxy && node --test test/proxy.test.ts
```

Stand-ins for `codex app-server` and cheapturn (`test/fake-bin/`) check redacted `localImage` conversion, zero images forwarded, failed reads, both `#pixels` cases and the final `--` before the file. Run `npm test` in this directory to include the [desktop launcher tests](desktop.md#automated-checks).
