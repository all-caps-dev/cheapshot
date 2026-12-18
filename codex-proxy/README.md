# cheapshot codex-proxy

A stdio pass-through in front of `codex app-server`. Codex clients that start their engine through it can take a pasted or dragged image, and the engine gets cheapshot's redacted OCR text in its place. The image itself is never forwarded.

> **Beta.** Redaction is best-effort: an OCR misread or an unfamiliar format can leave a secret unmasked.

## What it changes

| Message | Change |
| --- | --- |
| `model/list` answer | Every model gets `image` in `inputModalities`, so the client accepts an image. The result carries `"cheapshotProxy": "cheapshot-codex-proxy/1"`, which a launcher can check to know the proxy is the engine it talks to. |
| `turn/start`, `turn/steer`, `thread/queue/add`, `thread/queue/update` | Each `localImage` item in `params.input`, and each `image` item with an inline `data:` URL, is read by `cheapshot --json` and replaced with a text item holding the redacted text. One converter serves all four methods. |
| A failed read | The whole request is answered with a JSON-RPC error (code `-32000`) and nothing is forwarded. A remote image URL or an uploaded file id is refused the same way, since there are no local bytes to read, and so is a `turn/start` whose `toolOutput` holds an `input_image` item. |

Every other message passes through unchanged and in order. A run without the `app-server` subcommand runs the real binary directly; options may come before it (`codex -c key=value app-server ...`).

Every client message is checked as it is written to the engine: image items in it (`localImage`, `image`, `input_image`, at any depth) are counted. Each converted or refused request logs a line ending `image items forwarded: N` to stderr (and to `CHEAPSHOT_CODEX_PROXY_LOG` when set), and any message that carries one logs a line too. N must stay 0: a request from the four methods above that would still carry an image item is refused instead of sent.

## Requirements

- macOS 13 or newer and cheapshot 0.7.1 or newer (it reports that it redacted; older output is refused).
- Node 22.18 or newer: the proxy is TypeScript that Node runs directly, with no build step and no dependencies.

## Run

```sh
CHEAPSHOT_CODEX_BIN=/path/to/real/codex codex-proxy/src/proxy.ts app-server
```

| Variable | Meaning |
| --- | --- |
| `CHEAPSHOT_CODEX_BIN` | The real codex binary. Required; the proxy exits 2 without it, or when it names the proxy itself. |
| `CHEAPSHOT_BIN` | The cheapshot binary. Default: `/opt/homebrew/bin/cheapshot`, `/usr/local/bin/cheapshot`, then `PATH`. |
| `CHEAPSHOT_CODEX_PROXY_LOG` | A file that also gets the log lines. |

## Limits

- Only the four methods above are converted. Other ways items reach a thread (for example `thread/inject_items` or `review/start`) pass through as they are, and an image item in them shows in the forwarded count.
- The engine behind the proxy should keep a text-only model list, so a proxy bug blocks an image instead of sending it.
- Codex keeps the original image in its local session files and may keep clipboard temp files; the proxy does not change that.

## Tests

```sh
cd codex-proxy && node --test test/proxy.test.ts
```

Two tests, with a fake `codex app-server` and a fake cheapshot (`test/fake-bin/`): a `localImage` leaves as redacted text with 0 image items forwarded, and a failed read rejects the whole turn with nothing forwarded.
