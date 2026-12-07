# Site pages and README claims they repeat

Advisory inventory for CHE-589. Read only: no site file was changed. This document lists every page that ships under the docs site, the route it publishes at, and the README section whose claims it repeats.

Scope: no reviewed commit; every citation is checked against the current tree origin/main e5a2ec19 (review pass, 2026-12-07). The build ran on 6f0ac742. No site file changed between the two, but #230 reordered `README.md` (Claude Code first, a new T3 Code section), so every README line number below is the e5a2ec19 one.

## Summary

- There is no `site/src/pages` directory. The site is an Astro Starlight docs collection whose pages live in `site/src/content/docs` (`site/src/content.config.ts:15`). Starlight maps each content file to a route under the configured base, `/cheapshot/` (`site/astro.config.mjs:11`), so the page files below are the site pages.
- 16 page files exist: 12 top-level pages and 4 research pages. `site/src/content/docs/index.mdx` is the splash home page at `/cheapshot/`; the rest are documentation pages.
- 11 pages repeat a README section directly: index, introduction, install, claude-code, mcp, use, redaction, ledger, video, pdf, and docling. The docling page is linked from the README's PDF section rather than repeating a whole section.
- 4 research pages are covered only by the README's Docs line, which says the site has "the research notes" (`README.md:96`). They do not repeat a README section.
- The credits page has no README counterpart. The README has no credits section; the nearest pointer is the Docs line (`README.md:96`).
- No translated page copies exist. `es`, `ar`, and `zh` are configured in `site/i18n.mjs:39-43`, but there are no `site/src/content/docs/<locale>/` folders, so every language is off (`site/i18n.mjs:169`) and the site is English only. `site/src/content/i18n/zh-Hans.json` is a Starlight UI-strings file, not a page copy (`site/src/content.config.ts:19-24`).
- The README is shorter than the site. Most differences are omissions where the site documents flags and behaviour the README does not mention. A few are wording differences that overstate or narrow a claim, listed under "Claims that differ from the README".

## Pages

| Page file:line | Route | README section it repeats (file:line) | Notes |
|---|---|---|---|
| `site/src/content/docs/index.mdx:3` | `/cheapshot/` | Intro (`README.md:3`), Why (`README.md:28`) | Splash hero and three cards. Adds measured token numbers (`index.mdx:29-34`, `:46-47`) the README does not carry. |
| `site/src/content/docs/introduction.mdx:8` | `/cheapshot/introduction/` | Why (`README.md:28`) | Expands the token-cost argument. Adds the OpenRouter model-count claim (`introduction.mdx:70-72`) and a turns table (`:45-50`). |
| `site/src/content/docs/install.md:20` | `/cheapshot/install/` | Install (`README.md:32`) | Repeats the Homebrew and source commands. Adds requirements and the "Ask your agent" block. |
| `site/src/content/docs/claude-code.md:6` | `/cheapshot/claude-code/` | Claude Code (`README.md:7`), T3 Code (`README.md:24`) | Repeats the plugin install, Read-hook behaviour, allow, strict mode and warm-up summary (`README.md:15-20`) and the T3 Code attached-image skip (`claude-code.md:154-155`). Adds warm-up internals, rules lookup, PDF handling, status-line and version details. |
| `site/src/content/docs/mcp.md:6` | `/cheapshot/mcp/` | MCP (`README.md:86`) | Repeats the `npx -y cheapshot-mcp@0.1.4` command, the three tools and the resource. Adds per-host setup, tool argument tables, environment variables and limits. |
| `site/src/content/docs/use.md:6` | `/cheapshot/use/` | Use (`README.md:43`) | Repeats the command list and exit codes. Adds input modes, clipboard, redaction flags, JSON output, masked copy, recognition, PDF, video and ledger flags. |
| `site/src/content/docs/redaction.md:6` | `/cheapshot/redaction/` | Redaction (`README.md:55`) | Repeats redaction-on-by-default and the rule table (38 rows, matching "Thirty-eight" at `README.md:57`). Adds the validator detail, the version 2 rules file, text mode and the "other thing it is for" section. |
| `site/src/content/docs/ledger.md:6` | `/cheapshot/ledger/` | Ledger (`README.md:75`) | Repeats the ledger path, one-line shape, `--by-mode`, `--by-session` and `--via`. Adds migration, `saved_real` detail and PDF-estimate notes. |
| `site/src/content/docs/video.md:6` | `/cheapshot/video/` | Video (`README.md:59`) | Repeats `--video`, scene frames, `--frames-at` and `--chapters`. Adds the ffmpeg filter chain, tuning defaults and measured runs. |
| `site/src/content/docs/pdf.md:6` | `/cheapshot/pdf/` | PDF (`README.md:67`) | Repeats the text lane, scan lane, `--pages` and `--force-ocr`. Adds the layer check, per-page lane JSON and coordinate spaces. |
| `site/src/content/docs/docling.md:6` | `/cheapshot/docling/` | PDF, final sentence (`README.md:73`) | The README links to this page for `scripts/docling-save`; the page is the full Docling workflow, not a repeat of the PDF section. |
| `site/src/content/docs/credits.md:6` | `/cheapshot/credits/` | None; nearest README line is Docs (`README.md:96`) | Dependency, prior-art and borrowed-idea lists. The README has no credits section. |
| `site/src/content/docs/research/no-llm.md:6` | `/cheapshot/research/no-llm/` | Docs (`README.md:96`) | Research note on why no LLM sits in the pipeline. Only the README's "research notes" pointer covers it. |
| `site/src/content/docs/research/pdf-pipeline.md:6` | `/cheapshot/research/pdf-pipeline/` | Docs (`README.md:96`) | Pasted external PDF knowledge-base pipeline notes. Only the "research notes" pointer covers it. |
| `site/src/content/docs/research/structured-output.md:6` | `/cheapshot/research/structured-output/` | Docs (`README.md:96`) | Document-structuring framework comparison. Only the "research notes" pointer covers it. |
| `site/src/content/docs/research/video-frames.md:6` | `/cheapshot/research/video-frames/` | Docs (`README.md:96`) | Video frame extraction research. Only the "research notes" pointer covers it. |

## Claims that differ from the README

1. **Home page narrows the hardware claim.** `site/src/content/docs/index.mdx:24` says "Runs on any Mac made after 2019 running macOS 13 or later." `README.md:37` says "macOS 13 or newer" for the universal binary, `README.md:41` says Apple silicon is tested and Intel best-effort, and `site/src/content/docs/install.md:8` says "A Mac on macOS 13 or later" with no year cutoff. macOS 13 supports some Macs from 2017 and 2018, so the home page is narrower than both the README and its own install page.

2. **README understates exit code 3.** `README.md:53` says "3 (`--clipboard` only) blank after a retry, likely a cold start, so try again." `site/src/content/docs/use.md:84-86` says blank text is exit 1, and exit 3 applies only when a screenshot-like image is still blank after the retry. `site/src/content/docs/use.md:94-98` adds exit 3 for `--clipboard-out` when OCR cannot prove the masked copy safe. The README's one-line summary reads as if every blank clipboard read is 3; the page says plain blank text is 1.

3. **README documents only the old rules-file form.** `README.md:57` describes custom rules as a JSON array. `site/src/content/docs/redaction.md:145-173` documents the version 2 object with `preset`, `disabled`, rule groups and named presets. `site/src/content/docs/use.md:112-125` documents `--preset`, `--all-rules` and `--list-rules`. The site claims more; the README is incomplete rather than contradicted. (`README.md:16` now says agent reads ignore the file's presets and switches, but still does not name the version 2 form.)

4. **README's command list is much shorter.** `README.md:45-51` shows five commands, and other README sections add `--video`, `--frames-at`, `--chapters`, `--pages`, `--force-ocr`, `--ledger`, `--by-mode`, `--by-session`, `--days`, `--session`, `--via` and `--rules` (`README.md:57-84`), with `--newest` named only in the exit-code line (`README.md:53`). `site/src/content/docs/use.md:6-27` also shows `mask`, `--preset`, `--list-rules`, `--stats`, `--newest`, `--raw` and `--clipboard-out`, none of which the README lists as a command.

5. **README overstates the PDF layer check.** `README.md:73` says a page keeps its PDFKit text layer "only when that layer accounts for every line the OCR reads". `site/src/content/docs/pdf.md:20-23` says an OCR line of four or more words counts as missing when more than half of its word pairs appear nowhere in the layer, and one missing line rejects the layer. A short line under four words missing from the layer would not reject it under the page's rule, so the README's "every line" is stricter than the page.

6. **README's clipboard "file" is broader than the page.** `README.md:50` says `--clipboard` reads "the copied image or file". `site/src/content/docs/use.md:75-76` says it reads "the one file copied in Finder (an image or a PDF), else the image on the clipboard", and `site/src/content/docs/use.md:82` says clipboard text is never read. A copied text file is not read; the README's "file" could be read as any file.

7. **README omits the scan-lane trigger.** `README.md:73` says "a garbled or gappy layer is replaced by the OCR". `site/src/content/docs/pdf.md:30-32` adds that a page takes the scan lane when its text layer holds fewer than 20 non-whitespace characters. This is an addition, not a contradiction.

8. **Measured claims appear only on the site.** `site/src/content/docs/introduction.mdx:34` and `:45-50` give the 1,018-to-37 token example and the 50-turn table; `site/src/content/docs/index.mdx:29-34` repeats them; `site/src/content/docs/introduction.mdx:70-72` gives the OpenRouter 144-of-454 model count dated 2026-11-05; `site/src/content/docs/video.md:16-22` gives the two video measurements. `README.md:30` states the general saving argument but none of these numbers.

9. **Plugin and MCP version detail appears only on the site.** `site/src/content/docs/claude-code.md:75-82` and `:205-215` describe plugin 0.1.3 and 0.1.4 behaviour, binary version gates and `--all-rules`; `site/src/content/docs/mcp.md:152-153` describes the same split for cheapshot-mcp 0.1.3 and 0.1.4. `README.md:20` and `README.md:89` only pin `cheapshot-mcp@0.1.4`.

10. **Rule counts read as if they conflict.** `site/src/content/docs/ledger.md:26-27` says "0.6.0 adds 24 built-in rule entries", while `README.md:57` says "Thirty-eight built-in rules". The numbers describe different things, an increment and a total, but a reader comparing the two lines could take them as a conflict.

11. **Credits has no README repeat.** `site/src/content/docs/credits.md:6-69` lists dependencies, prior art and borrowed ideas. `README.md` has no credits section; its only site pointer is the Docs line (`README.md:96`).

Review note: the build's claim that the README's warm-up line omits the "names an image or PDF file" skip was true at 6f0ac742 but is gone at e5a2ec19: `README.md:19` now says the warm-up is "skipped on prompts that carry or name an image or PDF", matching `site/src/content/docs/claude-code.md:154-156`. It is struck, with its follow-up.

## Follow-ups

1. Decide the home page hardware claim. Either drop "made after 2019" from `site/src/content/docs/index.mdx:24` or add the cutoff to `site/src/content/docs/install.md:8` and `README.md:37`, so the three agree.
2. Update `README.md:53` to match `site/src/content/docs/use.md:84-86` and `:94-98`: blank clipboard text is exit 1, exit 3 is for a screenshot-like image still blank after the retry and for mask-safety failures.
3. Update `README.md:57` to name the version 2 rules file and `--preset`, `--all-rules` and `--list-rules`, or point at the Redaction and Use pages.
4. Add the missing commands to the Use block at `README.md:45-51`, or point it at the Use page. The ones no README section names: `mask`, `--preset`, `--list-rules`, `--stats`, `--raw` and `--clipboard-out`, plus `--newest` as a command.
5. Update `README.md:73` to say the layer check rejects a page when one OCR line of four or more words is missing (more than half its word pairs absent), rather than "every line", or say the PDF page has the exact check.
6. Clarify `README.md:50` to "the copied image or PDF file" so it matches `site/src/content/docs/use.md:75-76`.
7. Add the under-20-character scan-lane trigger to `README.md:73`, or link the PDF page for the lane rules.
8. Reconcile `site/src/content/docs/ledger.md:26-27` with `README.md:57` so the 24-added and 38-total figures are labelled as such.
9. Add a credits line or section to `README.md` near Docs (`README.md:94-96`) pointing at `/cheapshot/credits/`, or accept that credits is site-only.
10. If any language is switched on later, add `site/src/content/docs/<locale>/` copies for all 16 pages. `site/src/content/i18n/zh-Hans.json` covers UI strings only, so it does not satisfy the page-completeness rule in `site/i18n.mjs:103-139`.
