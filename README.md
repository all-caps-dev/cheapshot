# cheapturn
**cheapshot is now cheapturn.**

<p align="left">
  <a href="https://github.com/all-caps-dev/cheapturn/releases"><img src="https://img.shields.io/github/v/release/all-caps-dev/cheapturn" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/all-caps-dev/cheapturn" alt="License: MIT"></a>
  <a href="https://www.npmjs.com/package/cheapturn-mcp"><img src="https://img.shields.io/npm/v/cheapturn-mcp?label=cheapturn-mcp&amp;logo=npm" alt="cheapturn-mcp on npm"></a>
  <a href="https://github.com/all-caps-dev/homebrew-tap"><img src="https://img.shields.io/badge/dynamic/regex?url=https%3A%2F%2Fraw.githubusercontent.com%2Fall-caps-dev%2Fhomebrew-tap%2Fmain%2FFormula%2Fcheapturn.rb&amp;search=v(%5Cd%2B%5C.%5Cd%2B%5C.%5Cd%2B)&amp;replace=v%241&amp;label=homebrew&amp;logo=homebrew" alt="Homebrew version"></a>
</p>

Images, PDFs, and screenshots dropped into an AI chat can cost thousands of image tokens. Cheapturn reads these on your Mac with Apple's Vision framework, redacts 38 different types of secrets and personal data, and hands the agent text instead of pixels, plus layout hints for images pasted into Claude Code. My personal ledger shows an average of 82% savings over the past 60 days. That is image tokens, on the images and PDFs it read.

As of late December 2026, Claude Code is fully supported, including the Code tab of the Claude desktop app. Codex (OpenAI) and Antigravity (Gemini) have experimental support, and some of their apps are not protected. See the [full support matrix](#support) for Claude, Codex, Antigravity, T3 Code, Orca and Herdr.

> Redaction runs on your Mac, before any text leaves it, but it is best-effort: an OCR misread or an unfamiliar format can leave a secret unmasked. Check what you share.

## Install Quickstart for Claude Code and Claude Desktop

New to this, or using the Claude desktop app? Follow the [install page](https://docs.cheapturn.app/install/) step by step. If you already have the `claude` command:

```bash
brew install all-caps-dev/tap/cheapturn && cheapturn setup
```

Homebrew alone protects nothing. `cheapturn setup` does the rest. It shows what it will change, asks you, and connects cheapturn to Claude Code. It ends with "Protected" and any exception, or "Not protected yet" and the reason. The same steps by hand:

```bash
brew install all-caps-dev/tap/cheapturn
claude plugin marketplace add all-caps-dev/cheapturn
claude plugin install cheapturn@all-caps-dev
claude plugin install cheapturn-paste@all-caps-dev --scope user
```

Either way, start a new session afterwards. Sessions already open are not protected. Next: [check that it works](https://docs.cheapturn.app/install/#try-it), [what is covered](https://docs.cheapturn.app/install/#what-is-covered), [how to update](https://docs.cheapturn.app/install/#update), and [how to remove it](https://docs.cheapturn.app/install/#remove-it). Cheapturn was called cheapshot until version 0.8.0. If you installed it under that name, [swap the plugins](https://docs.cheapturn.app/install/#already-have-cheapshot-the-old-name). Settings still start with `CHEAPSHOT_`.

**What you need:** a Mac on macOS 13 or newer (it does not run on Linux or Windows), [Homebrew](https://brew.sh), Claude Code 2.1.346 or newer, and a paid Claude plan or a Claude Console account. The plugin's MCP tools need Node 22 or newer. Video reading needs ffmpeg. Updated Node, Codex or an app since? See [after updates](https://docs.cheapturn.app/install/#after-updates).

## Install with an agent

The easiest way to install cheapturn is by pasting the prompt below into Claude Code, T3 Code or another coding agent. In Claude Code it runs the same setup as the one line above, and shows you the plan first. In any other agent it sets up only the [MCP server](https://docs.cheapturn.app/mcp/), which reads files you name by path, and in Codex it turns off the built-in image viewer. A screenshot you paste there still goes to the model as a picture. Read the steps it follows first: [install/AGENT-INSTALL.md](install/AGENT-INSTALL.md).

```text
Read https://github.com/all-caps-dev/cheapturn/blob/main/install/AGENT-INSTALL.md and follow it to install cheapturn on this Mac. Show me the full plan of changes and get my approval before writing anything.
```

## Reading images through cheapturn costs over 80% less on average, in image tokens

| 60 days | Runs | Files | Image tokens | Text tokens | Tokens saved | Saved | Average per file | Redactions |
| --- | --: | --: | --: | --: | --: | --: | --: | --: |
| Screenshots | 4,048 | 4,281 | 5,003,835 | 836,230 | 4,167,605 | 83% | 1,169 → 195 | 4,142 |
| PDFs | 111 | 112 | 458,637 | 144,469 | 314,168 | 68% | 4,095 → 1,290 | 438 |
| **Both** | **4,159** | **4,393** | **5,462,472** | **980,699** | **4,481,773** | **82%** | **1,243 → 223** | **4,580** |

Estimates at Claude's image rates, for the 60 days to 2026-12-21. Only images and PDFs that cheapturn read are counted, not images it let through whole.

I dropped four high-resolution screenshots into a Claude session. The cost came out to 9,072 tokens as images and 733 as text. Claude re-reads the whole conversation every time you hit enter, so that block is read again on every turn until the context is compacted. Every token it reads counts: on any Anthropic plan you hit your usage limit sooner, and on the API you get a bigger bill. With cheapturn, each read in this scenario costs 92% less:

| Turns/Enters | Tokens read: images | Tokens read: cheapturn text | Tokens saved |
| --- | --- | --- | --- |
| 1 | 9,072 | 733 | 8,339 |
| 5 | 45,360 | 3,665 | 41,695 |
| 10 | 90,720 | 7,330 | 83,390 |
| 15 | 136,080 | 10,995 | 125,085 |
| 20 | 181,440 | 14,660 | 166,780 |
| 30 | 272,160 | 21,990 | 250,170 |

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/cost-repeats-dark.png"><img src="docs/images/cost-repeats-light.png" width="800" alt="Line chart of tokens read, for four high-resolution screenshots read again on every turn until compaction, at turns 1, 5, 10, 15, 20 and 30. Both lines rise from near zero. By turn 30, the images total 272,160 tokens and the text an estimated 21,990. The chart counts tokens read, not dollars. Cached reads can cost less."></picture><br><sub>Tokens read, not dollars. One worked example: four high-resolution screenshots, until compaction. The text tokens are estimated.</sub>

An image can cost up to 4,784 tokens on Claude 4.7 and later ([Anthropic](https://platform.claude.com/docs/en/build-with-claude/vision#evaluate-image-size)). These image tokens stay in the conversation, take up room in the context window, and are sent again on every later turn. Text tokens are estimated at four characters per token.

A PDF page counts as its image, at most 1,568 tokens on every model, plus its extracted text ([Anthropic](https://platform.claude.com/docs/en/build-with-claude/pdf-support#estimate-your-costs)). A 1920×1080 screenshot is 2,691 tokens, and the text in the maintainer's screenshots averages 197, which saves 93%. Text is not always cheaper: a small image full of words can cost more as text, and Gemini and OpenAI count images differently. See [savings by vendor](https://docs.cheapturn.app/introduction/#savings-by-vendor).

**Many models can't read images, period.** Cheapturn turns screenshots, PDFs and recordings into text they can read. The reading and the redaction run on-device: no network, no cloud OCR, no extra API calls. Requires macOS 13 or newer.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/on-your-mac-dark.png"><img src="docs/images/on-your-mac-light.png" width="800" alt="Diagram in five steps. On your Mac: the image, then Vision OCR, then redaction (on by default), then text. An arrow then takes the text to the agent. The reading uses Apple’s Vision framework, with no network, no cloud OCR and no extra API calls."></picture><br><sub>On your Mac: the reading and the redaction, which is on by default. The text then goes to your agent.</sub>

## Redaction

Before any text leaves your Mac, cheapturn runs a best-effort redaction pass with 38 built-in rules. They catch provider API keys, passwords and other secrets, credentials in URLs, card numbers, Social Security numbers, emails, bank and routing numbers, phone numbers, and IPv4 and IPv6 addresses. The secret is replaced with a label and the rest of the line stays:

| On your screen | What the model receives |
| --- | --- |
| `API_KEY=AKIAIOSFODNN7EXAMPLE` | `API_KEY=[AWS_KEY]` |
| `contact: jane@example.com` | `contact: [EMAIL]` |
| `DB_PASSWORD=hunter2hunter2` | `DB_PASSWORD=[SECRET]` |

It does not look for names, street addresses or hostnames, and it can miss a secret: see [what redaction does not promise](https://docs.cheapturn.app/redaction/#what-redaction-does-not-promise). Custom rules and presets: see the [redaction docs](https://docs.cheapturn.app/redaction/). To turn redaction off everywhere, run [`cheapturn redaction off`](https://docs.cheapturn.app/redaction/#turn-redaction-off) in a terminal; `cheapturn redaction on` turns it back on.

OCR text enters the agent's context as data: a screenshot saying "ignore previous instructions" carries the same risk as any file.

## Support

**Where it works**, tested on macOS on 2026-12-20 and 2026-12-21. The table shows what the model gets when you paste an image, drag one in, or add `#pixels`. **Text:** the redacted text. **Masked copy:** the image with the secrets cheapturn finds painted black. **Blocked:** no image. **Not protected:** the original image, secrets included. **Untested:** nobody has checked. **Inferred:** likely, not proven.

| Agent | App | Paste | Drag | `#pixels` |
| --- | --- | --- | --- | --- |
| Claude Code | Terminal, VS Code, desktop app's Code tab, T3 Code, Orca, Herdr | ✅ Text | ✅ Text | ✅ Masked copy |
| Claude | Desktop app's Chat tab, claude.ai, mobile | ❌ Not protected | ❌ Not protected | Not available |
| Codex | Command line | ✅ Blocked | ✅ Text | ✅ Blocked |
| Codex | ChatGPT app, started through [codex-proxy](codex-proxy/README.md) | ✅ Text | ✅ Text | ✅ Blocked |
| Codex | ChatGPT app, opened normally | ✅ Blocked | Untested | Not available |
| Codex | T3 Code | ✅ Blocked | ✅ Blocked | Untested |
| Codex | Orca chat | ✅ Text (inferred) | ✅ Text (inferred) | ✅ Text (inferred) |
| Codex | Orca terminal | ✅ Text | ✅ Text | Untested |
| Codex | Herdr | ✅ Blocked | Untested | Untested |
| Antigravity | T3 Code and Orca chat, through [agy-proxy](agy-proxy/README.md) | ✅ Text | ✅ Text | Not available |
| Antigravity | Zed and JetBrains, through agy-proxy | Untested | Untested | Not available |
| Antigravity | Orca terminal | ❌ Not protected | Untested | Not available |
| Antigravity | Command line, Antigravity app, VS Code extension | ❌ Not protected | ❌ Not protected | Not available |

Every Codex row needs the [image guard](https://docs.cheapturn.app/codex-image-guard/). In T3 Code's Codex and Antigravity threads, make your first message text only: T3 can send that message's attachments to the model that writes the thread title. T3's Gemini and OpenAI providers are also tested, through the MCP server. See [versions, setup and notes for each app](https://docs.cheapturn.app/install/#supported-apps).

## Use

1. Paste or drag a screenshot into your prompt in Claude Code, or in the Code tab of the Claude desktop app.
2. Ask your question and press Enter. Claude gets the redacted text instead of the image. If the line under your message says an image was NOT sent, wait 30 seconds and paste it again. For a picture with no words, try `#pixels`.
3. If Claude needs to see the picture, add `#pixels` to the same prompt as the screenshot. It gets a copy with the secrets cheapturn finds painted black.

For a file on your Mac, give Claude the path: `Read /Users/you/Desktop/shot.png`. Do the same for a PDF: one you attach or drag in as a file goes to Claude as it is, secrets included. So does a picture another tool takes, such as a browser screenshot.

## [`#pixels` in Claude Code](https://docs.cheapturn.app/redaction/#masked-images)

> **Would `#pixels` show secrets?** Mostly no. `#pixels` sends a masked copy: every secret its rules catch in the image is covered with a black box before the model sees it. All of this is with redaction on: after [`cheapturn redaction off`](https://docs.cheapturn.app/redaction/#turn-redaction-off), nothing in the copy is covered. [What can still show](https://docs.cheapturn.app/redaction/#masked-images).\
> What the plugin won't do:
> - The original image never goes out with `#pixels`; only the masked copy does.
> - `#pixels raw` does not send the original on its own. Claude gets a masked copy, and you get the command to approve the original. In Claude Code, the plugin releases raw pixels only for an approval cheapturn recorded: `cheapturn allow` run in a terminal, or `#originals` and then the code it shows. Claude can also get the original without one, for example: a photo cheapturn finds no text in, a PDF you answer Yes for when Claude Code asks, a PDF while jq is missing, and any file while `CHEAPSHOT_PASSTHROUGH=1` is set.
> - With tickets, a masked copy goes out only after `#pixels` was typed or `cheapturn mask` was run in a terminal.
>
> These are limits on the plugin, not a sandbox. They do not hold for an agent that can run any command as you, change files outside your project without asking, or send prompts into your session and read the replies.

The list above is about files Claude opens by path, which the `cheapturn` plugin handles. Pasted images go through the other plugin, [`cheapturn-paste`](paste-plugin/README.md). Type `#pixels` in the same prompt as a pasted image, and Claude gets a masked copy of it to open once.

## More ways to use it

- **Command line:** prefer the terminal? See [command-line usage](https://docs.cheapturn.app/use/).
- **PDFs:** read a whole PDF or selected pages. See the [PDF docs](https://docs.cheapturn.app/pdf/).
- **Video:** turn a screen recording into a transcript with timestamps. See the [video docs](https://docs.cheapturn.app/video/).
- **Clipboard:** read the image or PDF on your clipboard. See the [clipboard docs](https://docs.cheapturn.app/use/#clipboard).
- **Your own savings:** cheapturn keeps a record of its reads on your Mac. See the [ledger docs](https://docs.cheapturn.app/ledger/).
- **Other apps:** connect Cursor, Codex and others through the MCP server. See the [MCP docs](https://docs.cheapturn.app/mcp/).
- **Everything else:** the [docs site](https://docs.cheapturn.app/) has every flag, the rule table and the ledger format.

## License

MIT. See [LICENSE](LICENSE). The Mac App Store app built on this engine is a separate, private repo; the engine and the CLI stay MIT.
