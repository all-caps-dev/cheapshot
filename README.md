# cheapshot

Give your coding agent the words on your screen, not the pixels: on-device OCR that redacts secrets first and shows you the tokens it saved. Full writeup: [Everything to Save, Nothing to Trust](https://ilano.fyi/writing/nothing-to-trust/).

> **Beta.** Saving tokens is the main use. Redaction is best-effort: an OCR misread can leave a secret unmasked (CHE-207). Check CLI output before you share it; the plugin hook and MCP server hand text straight to the agent, so keep secrets off the screens you capture with them.

## Claude Code

```bash
brew install all-caps-dev/tap/cheapshot
claude plugin marketplace add all-caps-dev/cheapshot
claude plugin install cheapshot@all-caps-dev
```

- **The binary.** The plugin does not bundle it; brew it first (that also installs `jq`).
- **Text, not pixels.** A `PreToolUse` hook on `Read` turns images and PDFs into redacted text plus one line on tokens saved. Redaction is on by default: the built-in rules plus your own rules file (`--rules`, else `$CHEAPSHOT_RULES`, else `rules.json` next to the ledger; agent reads ignore its presets and switches).
- **Pixels once.** When the agent needs layout, run `cheapshot allow <path>` in a terminal to let it read the pixels once. It is a speed bump that stops cheapshot offering the bypass, not a sandbox. The agent can run `cheapshot mask <path>` itself for a redacted copy, with flagged lines painted black.
- **Failures.** A failed cheapshot run on an image denies the Read. `CHEAPSHOT_STRICT=1` does the same for PDFs and the other failures instead of passing pixels through. `CHEAPSHOT_PASSTHROUGH=1` turns the hook and warm-up off for a session.
- **Warm-up.** A second hook on `SessionStart` and `UserPromptSubmit` runs `cheapshot warm` in the background, at most once every 90 s, skipped on prompts that carry or name an image or PDF. It reads only an image built into the binary, so Vision is warm before a real read. The Read hook waits up to 20 s for a running warm-up. `CHEAPSHOT_NO_WARM=1` turns the warm-up off.
- **Skill and MCP.** The plugin also ships a skill (work from OCR text unless layout matters) and an MCP server (`plugin/.mcp.json`, pinned to `cheapshot-mcp@0.1.6`) with tools `cheapshot_ocr`, `cheapshot_video`, `cheapshot_ledger` and resource `cheapshot://ledger`.

OCR text enters the agent's context as data. A screenshot of a web page containing "ignore previous instructions" is now text in context, the same risk as reading any file.

## T3 Code

T3 Code's Claude provider runs the Claude Code harness, so a plugin installed with the commands above loads there too: the hooks, the skill, and the plugin's MCP tools. The warm-up hook skips a prompt that carries T3 Code's `[Attached image ...]` line. For a T3 Code provider that is not Claude, use the standalone MCP server (`npx -y cheapshot-mcp@0.1.6`, below).

## Why

An image costs `ceil(width / 28) x ceil(height / 28)` tokens after Claude shrinks it to fit its limits: up to 4,784 tokens on Claude 4.7 and later, up to 1,568 on older models. cheapshot counts at the newer tier; `CHEAPSHOT_IMAGE_TIER=standard` counts at the older one. The image stays in the conversation and is sent again with every later turn (at the cache-read rate when prompt caching hits). The words are usually all the agent needed. Screenshots are also full of things you do not want in an agent's context, so cheapshot redacts by default. Apple Vision framework. No network. No API cost. macOS only.

## Install

```bash
brew install all-caps-dev/tap/cheapshot
# or from source:
make                 # universal binary at ./cheapshot, macOS 13 or newer
sudo make install    # copies it to /usr/local/bin (PREFIX=... to change)
```

Needs Xcode to build from source; the universal build uses the Xcode build system, which the command line tools alone do not provide. Apple silicon is the tested target and Intel is best-effort. `--video` needs ffmpeg, found on your PATH or in the usual install folders.

## Use

```bash
cheapshot shot.png                 # OCR one file, redacted
cheapshot --json shot.png          # text, lines with boxes, redaction counts
cheapshot --cleanshot              # newest CleanShot capture (falls back to ~/Desktop)
cat notes.txt | cheapshot --text - # redact text, no OCR
cheapshot --clipboard              # the copied image or file, always redacted; never clipboard text
```

Exit codes: 0 ok, 1 an input failed (its `--json` entry carries `"error"`), 2 usage error, 3 (`--clipboard` blank after a retry, likely a cold start, so try again; `redact` when a copy is refused; `warm` when the Vision warm-up fails). An empty or unreadable `--newest` or `--cleanshot` folder is an input failure: exit 1, and the message names the folder. Beside `--json`: `--raw` turns redaction off, `--stats` prints token savings, `--min-conf` sets the confidence floor (default 0.3), `--no-ledger` skips the ledger line, and `--no-text-files` sends text names to the image decoder (the MCP server passes it). `cheapshot mask <image> [--out <file.png>]` writes a masked PNG copy and allows only that copy for five minutes.

## Redaction

Add your own rules with `cheapshot --rules my-rules.json shot.png`. Thirty-eight built-in rules catch provider keys, passwords and other `KEY=value` secrets, credentials in URLs, cards, bank numbers, contact details, and IPv4 and IPv6 addresses, ordered most specific first; your own rules run before them and are a JSON array: `[{"name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "caseInsensitive": true}]`. The file can also be a version 2 object (`version`, `preset`, `disabled`, `presets`, `rules`) that switches built-in rules off; `--preset <name>` uses a preset for one run instead of the file's (`everything`, `secrets-only`, or one the file defines; an unknown name exits 2), `--all-rules` ignores every preset and switch so every built-in rule runs, and `--list-rules [--json]` lists the built-ins as on, off or partial under the current file and `--preset`.

## Video

```bash
cheapshot --video screen.mp4
```

ffmpeg hands over only the frames where the screen changed, cheapshot OCRs those locally, drops near-duplicate screens, and prints a timestamped transcript. A screen that is scrolled or talked over has no cut to detect: `--frames-at 2:00,13:20` reads exact times and `--chapters meta.json` reads one frame per yt-cc chapter ([docs](https://all-caps-dev.github.io/cheapshot/video/#cut-free-screens)). `--scene <f>` (default 0.25), `--max-frames <n>` (default 200) and `--dedupe <f>` (default 0.90) tune detection.

## PDF

```bash
cheapshot --pages 3-5 report.pdf
```

Every page is rendered and OCR'd; a page keeps its PDFKit text layer only when that layer accounts for every line the OCR reads, so a garbled or gappy layer is replaced by the OCR, and `--json` reports the lane per page. `--force-ocr` skips the layer entirely. `--pages` on a non-PDF input is a usage error (exit 2). To keep a PDF as Docling markdown and JSON plus cheapshot's page text, see `scripts/docling-save` and the [Docling page](https://all-caps-dev.github.io/cheapshot/docling/). `cheapshot redact (--out-dir <dir> | --beside) [--on-clash suffix|skip|error] [--rules <file>] [--min-conf <f>] [--quality <f>] [--pages N|N-M] [--max-pages <n>] [--dpi <n>] [--dry-run] [--json] [--no-ledger] [--] <file>...` writes a redacted copy of each image or PDF (`<name>-redacted.<ext>`), never changing the original; a PDF copy is a new PDF of page pictures, so its text is not searchable, and `--dry-run` names each copy and writes nothing. A copy follows the rules file's preset and switches; `redact` does not accept `--all-rules` or `--preset` yet, so check `--list-rules` (with the same `--rules <file>`, if you gave one) before sharing one.

## Ledger

```bash
cheapshot --ledger              # cumulative savings across every run
cheapshot --ledger --by-mode    # the same window split into video / image / pdf (--by-session: by caller id)
```

- **Where.** Every run appends one JSON line to `~/Library/Application Support/cheapshot/ledger.jsonl`, or to `$CHEAPSHOT_HOME/ledger.jsonl` when that variable is set, tagged with the mode it ran in: `image`, `pdf`, or `video`. `--text` writes none, unless `--cost-of <image|pdf>` names the file the text came from (text pulled out some faster way, such as `pdftotext`): then one `image` or `pdf` line prices that file from its pixel sizes alone, with no render or OCR, and `text_tokens` is the usual four-characters-per-token estimate.
- **Who asked.** `--session <id>` adds an opaque caller id, written verbatim and never interpreted, so the binary stays harness-neutral; the Claude Code plugin passes its session id. `--via read_hook|prompt_hook|mcp|cli|auto_ocr` records which caller asked for the run; the plugin's Read hook passes `read_hook` and cheapshot-mcp passes `mcp`. `auto_ocr` is a prompt hook that read a file the prompt names by path, whose pixels never reach the model, so it counts as real savings. `--ledger --json` keeps `prompt_hook` lines (text added beside a pasted image, whose pixels already went to the model) apart in `saved_real`, `saved_alongside` and `percent_real`.
- **Before you count money.** `--by-mode` matters before you turn the total into money. Screenshots are close to real avoided spend, because you would have pasted them into a model. Video frames usually are not: nobody was ever going to upload a recording frame by frame, so that share of the total is a capability rather than a bill you dodged. It combines with `--json` (adds a `modes` array) and `--days`.

## MCP

```bash
npx -y cheapshot-mcp@0.1.6
```

Standalone stdio server for any other MCP host (Cursor, Cline, Codex CLI, OpenCode, pi, oh-my-pi, Claude Desktop, or non-Claude providers in T3 Code; the Claude Code plugin already bundles it). Tools `cheapshot_ocr`, `cheapshot_video`, `cheapshot_ledger`; resource `cheapshot://ledger`. It shells out to the same binary. Pin an exact version, as above.

## Docs

https://all-caps-dev.github.io/cheapshot/ has every flag, the rule table, the ledger format, and the research notes.

## License

MIT. See [LICENSE](LICENSE). The Mac App Store app that will sit on this engine is a separate, private repo; the engine and the CLI stay MIT.
