# cheapshot codex-proxy

A stdio pass-through in front of `codex app-server`. Codex clients that start their engine through it can take a pasted or dragged image, and the engine gets cheapshot's redacted OCR text in its place. The image itself is never forwarded.

> **Status.** Tested on macOS on 2026-12-20 with the ChatGPT desktop app 26.1215.40051 and Codex CLI 0.179.0: paste and drag by hand, and the `#pixels` refusal by script against the real engine. Not tested as Orca's Codex command. The `#pixels` refusal is in v0.7.3 and not in v0.7.2.

> **Beta.** Redaction is best-effort: an OCR misread or an unfamiliar format can leave a secret unmasked.

## What it changes

| Message | Change |
| --- | --- |
| `model/list` answer | Every model gets `image` in `inputModalities`, so the client accepts an image. The result carries `"cheapshotProxy": "cheapshot-codex-proxy/1"`, which a launcher can check to know the proxy is the engine it talks to. |
| `turn/start`, `turn/steer`, `thread/queue/add`, `thread/queue/update` | Each `localImage` item in `params.input`, and each `image` item with an inline `data:` URL, is read by `cheapshot --json` and replaced with a text item holding the redacted text. One converter serves all four methods. |
| A failed read | The whole request is answered with a JSON-RPC error (code `-32000`) and nothing is forwarded. A remote image URL or an uploaded file id is refused the same way, since there are no local bytes to read, and so is a `turn/start` whose `toolOutput` holds an `input_image` item. |
| `#pixels` with an image | A request whose `params.input` holds an image item and a text item with the `#pixels` marker (a whole word, any case) is refused the same way, before any read: Codex gets images only as redacted text, never as pixels. Without an image the marker is ordinary text. |
| After a converted request | The client gets one `hook/completed` notification for the thread (no turn id), whose single warning entry is a counts-only line such as `cheapshot -99% (1500→12 tok), 1 secret redacted`. It holds no OCR text, file names or redaction labels, and it is never sent to the engine. The Codex TUI shows it as a Hook row; T3 does not show it yet. |
| Redaction turned off | After a person runs [`cheapshot redaction off`](https://all-caps-dev.github.io/cheapshot/redaction/#turn-redaction-off), images still go only as text, but nothing in it is redacted. The text's header and the client's line both say so. Any other output without `"redacted": true` is still refused. |

Every other message passes through unchanged and in order. A run without the `app-server` subcommand runs the real binary directly; options may come before it (`codex -c key=value app-server ...`).

Every client message, whatever its method, is checked at the one point it is written to the engine. A message holding an image is blocked there and not sent. That means an item typed `image`, `localImage`, `input_image` or `inputImage`, an `imageUrl` or `image_url` key, or a string starting `data:image/`, at any depth. A blocked request gets a JSON-RPC error (`-32000`). An answer to an engine request goes to the engine as an error, so the engine does not wait on it. A notification is dropped, and a batch (a JSON array) is never forwarded: each request in it gets the error. Each converted, refused or blocked message logs a line holding `image items forwarded: N` to stderr (and to `CHEAPSHOT_CODEX_PROXY_LOG` when set). N is 0 by construction. A converted request's line ends `; tokens saved: M`, the image tokens minus text tokens cheapshot reported for each of that request's images (never below 0 per image), summed. Each read runs `cheapshot --json --session codex-proxy`, so `cheapshot --ledger --by-session` shows the proxy's reads as a `codex-proxy` row.

Requests stay in order behind a turn whose images are being read. Reading all of one request's images has a single 120 s deadline; past it, the request is rejected. A `turn/interrupt` cancels the read in progress the same way. Answers to engine requests, such as approvals, skip the queue.

## Requirements

- macOS 13 or newer and cheapshot 0.7.1 or newer (it reports that it redacted; older output is refused).
- Node 22.18 or newer: the proxy is TypeScript that Node runs directly, with no build step and no dependencies.

## Run

For local Codex threads in ChatGPT on macOS, use the [desktop launcher and verification steps](desktop.md).

```sh
CHEAPSHOT_CODEX_BIN=/path/to/real/codex codex-proxy/src/proxy.ts app-server
```

| Variable | Meaning |
| --- | --- |
| `CHEAPSHOT_CODEX_BIN` | The real codex binary. Required; the proxy exits 2 without it, or when it names the proxy itself. |
| `CHEAPSHOT_BIN` | The cheapshot binary. Default: `/opt/homebrew/bin/cheapshot`, `/usr/local/bin/cheapshot`, then `PATH`. |
| `CHEAPSHOT_CODEX_PROXY_LOG` | A file that also gets the log lines. |

## Limits

- Only the four methods above are converted. Any other message that carries an image (for example `thread/inject_items`, or a tool answer with an `inputImage`) is blocked, not converted.
- A `turn/interrupt` cancels whichever read is in progress, even one for another thread; that turn is rejected and the client can send it again.
- The engine behind the proxy should keep a text-only model list, so a proxy bug blocks an image instead of sending it. Regenerate that list after every Codex CLI update ([steps](https://all-caps-dev.github.io/cheapshot/codex-image-guard/#install)).
- Codex keeps the original image in its local session files and may keep clipboard temp files; the proxy does not change that.

## Tests

```sh
cd codex-proxy && node --test test/proxy.test.ts
```

The tests use a fake `codex app-server` and a fake cheapshot (`test/fake-bin/`): a `localImage` leaves as redacted text with 0 image items forwarded, a failed read rejects the whole turn with nothing forwarded, `#pixels` with an image is refused before any read, `#pixels` with no image is forwarded as text, and the cheapshot command line ends with `--` and the file.

The [desktop launcher tests](desktop.md#automated-checks) use a fake app. Run both files with `npm test` from this directory.
