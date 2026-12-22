# cheapshot

When you show an agent a screenshot, the words are often all it needs. Cheapshot reads screenshots, PDFs, screen recordings and videos on your Mac with Apple's Vision framework, redacts secrets on-device, and hands the agent text instead of pixels.

> **Beta** Redaction runs on your Mac, before any text leaves it, but it is best-effort: an OCR misread or an unfamiliar format can leave a secret unmasked. Check what you share.

**Using the Claude desktop app?** [Start with the install guide](https://all-caps-dev.github.io/cheapshot/install/), step by step.

**Where it works**, tested on macOS on 2026-12-20 and 2026-12-21. The [full table](https://all-caps-dev.github.io/cheapshot/install/#supported-apps) has each app's setup, versions and `#pixels` result, and what is untested. Codex needs the [image guard](https://all-caps-dev.github.io/cheapshot/codex-image-guard/). In [T3 Code](https://all-caps-dev.github.io/cheapshot/t3-code/)'s Codex and Antigravity threads, send text first: T3 can send the first message's attachments to the model that writes the thread title. T3's Gemini and OpenAI providers are also tested through the MCP server.

| Paste or drag an image | Where |
| --- | --- |
| ✅ The model gets redacted text | Claude Code in the terminal, VS Code, the desktop app's Code tab, T3 Code, Orca and Herdr. Codex in Orca's terminal, in Orca chat (inferred, not proven) and in the ChatGPT app through [codex-proxy](codex-proxy/README.md). Antigravity in T3 Code and Orca chat through [agy-proxy](agy-proxy/README.md) |
| ✅ The image is blocked | Codex in T3 Code. Paste only: the Codex command line (a drag goes as text), Codex in Herdr, and the ChatGPT app opened normally (drag untested in the last two) |
| ❌ **Not protected:** the model gets the original | Claude desktop app's Chat tab, claude.ai and mobile. Antigravity's command line, app and VS Code extension, and in Orca's terminal (drag untested there). [agy-plugin](agy-plugin/README.md) covers files Antigravity reads by path |

## Why

Four high-resolution screenshots cost 9,072 tokens as images and 733 as text. Claude re-reads the whole conversation every time you hit enter, so that block is read again on every turn until the context is compacted. Every token it reads counts: on any Anthropic plan you hit your usage limit sooner, and on the API you get a bigger bill. With cheapshot, each read in this scenario costs 91% less:

| Turns/Enters | Tokens read: images | Tokens read: cheapshot text | Tokens saved |
| --- | --- | --- | --- |
| 1 | 9,072 | 733 | 8,339 |
| 5 | 45,360 | 3,665 | 41,695 |
| 10 | 90,720 | 7,330 | 83,390 |
| 15 | 136,080 | 10,995 | 125,085 |
| 20 | 181,440 | 14,660 | 166,780 |
| 30 | 272,160 | 21,990 | 250,170 |

An image costs `ceil(width / 28) × ceil(height / 28)` tokens after Claude shrinks it to fit its limits, up to 4,784 tokens on Claude 4.7 and later ([Anthropic](https://platform.claude.com/docs/en/build-with-claude/vision#evaluate-image-size)). It stays in the conversation and is sent again on every later turn, at the cache-read rate when prompt caching hits. Text tokens are estimated at four characters per token. A PDF page counts as its image, at most 1,568 tokens on every model, plus its extracted text ([Anthropic](https://platform.claude.com/docs/en/build-with-claude/pdf-support#estimate-your-costs)). A 1920×1080 screenshot is 2,691 tokens, and the text in the maintainer's screenshots averages 197, which saves 93%. Text is not always cheaper: a small image full of words can cost more as text, and Gemini and OpenAI count images differently. See [savings by vendor](https://all-caps-dev.github.io/cheapshot/introduction/#savings-by-vendor).

Text is also the only way some models can see at all. Models served through an Anthropic-compatible endpoint, such as Claude Code pointed at DeepSeek, GLM or a local model, may not have vision. Cheapshot turns screenshots, PDFs and recordings into text they can read. Everything runs on-device: no network, no cloud OCR, no extra API calls.

## Install

```bash
brew install all-caps-dev/tap/cheapshot
```

macOS 13 or newer. Video reading needs ffmpeg. Updated Node, Codex or an app since? See [after updates](https://all-caps-dev.github.io/cheapshot/install/#after-updates).

## Use

```bash
cheapshot shot.png                  # read one file, redacted
cheapshot --json shot.png           # text plus boxes and redaction counts
cat notes.txt | cheapshot --text -  # redact text, no OCR
```

Exit codes: 0 ok, 1 an input failed, 2 usage error, 3 a `--clipboard` read that stayed blank, a `--clipboard-out` masked copy OCR could not prove safe, a copy `cheapshot redact` refused, a failed `cheapshot warm`, or a `--text --cost-of` run that could not be priced (the text still prints).

Clipboard: `cheapshot --clipboard` reads the one file copied in Finder (an image or a PDF), else the image on the clipboard, and prints the redacted text with the same counts, JSON and ledger line as a file read. Add `--clipboard-out` to put the result back as the clipboard's only item: a masked PNG for an image, or the redacted text for a PDF. Without `--clipboard-out` the clipboard is never written. With it, the clipboard is left untouched and the run exits 1 if the clipboard changed during the read. `--clipboard` is macOS only, and `--raw` is a usage error with `--clipboard`.

OCR text enters the agent's context as data. A screenshot of a web page containing "ignore previous instructions" is now text in context, the same risk as reading any file.

## Redaction

Before any text leaves your Mac, cheapshot runs a best-effort redaction pass with 38 built-in rules. They catch provider API keys, passwords and other secrets, credentials in URLs, card numbers, Social Security numbers, emails, bank and routing numbers, phone numbers, and IPv4 and IPv6 addresses. The secret is replaced with a label and the rest of the line stays:

| On your screen | What the model receives |
| --- | --- |
| `API_KEY=AKIAIOSFODNN7EXAMPLE` | `API_KEY=[AWS_KEY]` |
| `contact: jane@example.com` | `contact: [EMAIL]` |
| `DB_PASSWORD=hunter2hunter2` | `DB_PASSWORD=[SECRET]` |

Custom rules and presets: see the [redaction docs](https://all-caps-dev.github.io/cheapshot/redaction/).

## [`#pixels` in Claude Code](https://all-caps-dev.github.io/cheapshot/redaction/#masked-images)

> **Would `#pixels` show secrets?** Mostly no. `#pixels` sends a masked copy: every secret cheapshot can read in the image is covered with a black box before the model sees it.
>
> What can still show:
> 1. Text Vision didn't read: tiny, blurry, rotated or low-contrast text, or handwriting.
> 2. Secrets that aren't text: QR codes, barcodes, a face or a signature.
> 3. Text the redaction rules don't treat as a secret: a password with no recognizable shape and no label next to it.
>
> What can't happen:
> - The original image never goes out with `#pixels`; only the masked copy does.
> - `#pixels raw` sends nothing on its own. In Claude Code, raw pixels go out only after the person runs `cheapshot allow` in a terminal, or types `#originals` and then the code it shows them.
> - With tickets, nothing goes out unless `#pixels` was typed or a person ran `cheapshot mask` in a terminal; an original goes out only after `#originals` and its code.

These guarantees are for the `cheapshot` plugin's Read hook. The separate `cheapshot-paste` plugin (below) uses `#pixels` too: typed in a prompt that carries a pasted image, it sends a masked copy of that paste (secrets painted black) through the same one-view ticket, for that one prompt.

## Install with an agent

Paste this into Claude Code, T3 Code or another coding agent. Read the steps it follows first: [install/AGENT-INSTALL.md](install/AGENT-INSTALL.md).

```text
Read https://github.com/all-caps-dev/cheapshot/blob/main/install/AGENT-INSTALL.md and follow it to install cheapshot on this Mac. Show me the full plan of changes and get my approval before writing anything.
```

## Claude Code

New to this, or using the Claude desktop app? Follow the [install page](https://all-caps-dev.github.io/cheapshot/install/) step by step. If you already have the `claude` command:

```bash
brew install all-caps-dev/tap/cheapshot
claude plugin marketplace add all-caps-dev/cheapshot
claude plugin install cheapshot@all-caps-dev
claude plugin install cheapshot-paste@all-caps-dev --scope user
```

Then start a new session. `cheapshot` reads a path you give Claude, such as `Read /Users/you/Desktop/shot.png`. `cheapshot-paste` handles screenshots you paste or drag into a prompt; see [paste-plugin/README.md](paste-plugin/README.md).

## MCP server

A standalone stdio server for T3 Code's non-Claude providers and other MCP hosts. The Claude Code plugin already bundles it.

```bash
npx -y cheapshot-mcp@0.1.8
```

Tools: `cheapshot_ocr`, `cheapshot_video`, `cheapshot_ledger`. Resource: `cheapshot://ledger`. It runs the same binary, so install that with Homebrew first. Pin an exact version.

## Video

```bash
cheapshot --video screen.mp4
```

ffmpeg hands over only the frames where the screen changed. Cheapshot reads those locally, drops near-duplicate screens, and prints a timestamped transcript. Needs ffmpeg. See the [video docs](https://all-caps-dev.github.io/cheapshot/video/#cut-free-screens) for scrolled or talked-over screens.

## PDF

```bash
cheapshot --pages 3-5 report.pdf
```

Every page is OCR'd. A page's own text layer is used only when it matches what OCR reads. See the [PDF docs](https://all-caps-dev.github.io/cheapshot/pdf/).

## Ledger

```bash
cheapshot --ledger
```

Every run logs its token savings on your Mac, as estimates at Claude's image rates. Add `--by-mode` to split them by image, PDF and video. See the [ledger docs](https://all-caps-dev.github.io/cheapshot/ledger/) for what the numbers can't tell you.

## Docs

The [docs site](https://all-caps-dev.github.io/cheapshot/) has every flag, the rule table, the ledger format and the research notes.

## License

MIT. See [LICENSE](LICENSE). The Mac App Store app built on this engine is a separate, private repo; the engine and the CLI stay MIT.
