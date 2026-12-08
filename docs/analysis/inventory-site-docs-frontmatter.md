# Inventory: site docs pages and their frontmatter

Read-only inventory of every page under `site/src/content/docs`, taken at origin/main a63fa96d; every citation rechecked against the current tree, origin/main e5a2ec19, where no file under `site/` changed. Each row cites the frontmatter line it reports.

## Summary

- 16 pages exist under `site/src/content/docs`: 12 top-level pages and 4 pages under `research/`.
- All 16 carry a `title` and a `description` in YAML frontmatter opened at line 1 and closed at line 4, except `index.mdx`, which closes at line 20 because of its splash hero block (`site/src/content/docs/claude-code.md:2-3` as a normal example, `site/src/content/docs/index.mdx:2-5` and `site/src/content/docs/index.mdx:20` for the splash page).
- No page is missing a `title` or `description` (`site/src/content/docs/claude-code.md:2`, `site/src/content/docs/research/no-llm.md:2`). No page sets `draft: true`, `sidebar:`, `slug:` or `head:` in its own frontmatter (only `template` and `hero` appear, at `site/src/content/docs/index.mdx:4-5`).
- The docs collection loader takes only `**/[^_]*.{markdown,mdown,mkdn,mkd,mdwn,md,mdx}` with off-language folders excluded (`site/src/content.config.ts:15`, `site/i18n.mjs:247`), so underscore-prefixed partials and non-listed extensions are not pages. No such files are present.
- 15 of the 16 pages appear in the sidebar (`site/astro.config.mjs:32-51`). `index.mdx` is the splash homepage and is correctly absent from the sidebar.
- The only oddities are the three long, single-quoted research titles (the quotes are needed only where a value contains a colon), plus a body horizontal rule in `research/pdf-pipeline.md:10` that can be mistaken for a frontmatter close.

## Pages

| # | Page | Title (frontmatter) | Description (frontmatter) | Cited lines |
|---|---|---|---|---|
| 1 | `site/src/content/docs/claude-code.md` | Claude Code | Install the plugin, what the Read hook does, the allow escape hatch, and the injection note. | title `claude-code.md:2`, description `claude-code.md:3` |
| 2 | `site/src/content/docs/credits.md` | Credits | Everything cheapshot stands on, with links. Dependencies, tools, prior art, and borrowed ideas. | title `credits.md:2`, description `credits.md:3` |
| 3 | `site/src/content/docs/docling.md` | Save a PDF with Docling | docling-save, a companion script that keeps a PDF as Docling markdown, Docling JSON, the pictures and cheapshot's redacted page text, in one folder. | title `docling.md:2`, description `docling.md:3` |
| 4 | `site/src/content/docs/index.mdx` | Cheapshot | On-device OCR via Apple Vision frameworks lets any LLM read screenshots, PDFs and screen recordings, vision or not, with secrets redacted first. | title `index.mdx:2`, description `index.mdx:3`, splash template `index.mdx:4`, hero block `index.mdx:5` |
| 5 | `site/src/content/docs/install.md` | Install | What you need, then install with Homebrew, ask your agent, or build from source. | title `install.md:2`, description `install.md:3` |
| 6 | `site/src/content/docs/introduction.mdx` | The words in an image are often all your agent needs | On-device OCR with Apple's Vision framework gives any LLM, even one that can't read images, the words in your screenshots, screen recordings and PDFs, with secrets redacted first. | title `introduction.mdx:2`, description `introduction.mdx:3` |
| 7 | `site/src/content/docs/ledger.md` | Ledger | Where the ledger lives, the shape of one line, and how to total, export, or migrate it. | title `ledger.md:2`, description `ledger.md:3` |
| 8 | `site/src/content/docs/mcp.md` | MCP | The cheapshot-mcp server, its three tools, its one resource, and how to add it to any host. | title `mcp.md:2`, description `mcp.md:3` |
| 9 | `site/src/content/docs/pdf.md` | PDF | The text lane and the scan lane, page ranges, the JSON additions, and the coordinate spaces. | title `pdf.md:2`, description `pdf.md:3` |
| 10 | `site/src/content/docs/redaction.md` | Redaction | The built-in rule table, custom rules, the stdin text mode, and what redaction does not promise. | title `redaction.md:2`, description `redaction.md:3` |
| 11 | `site/src/content/docs/use.md` | Use | The command list, the flag groups, and the exit codes. | title `use.md:2`, description `use.md:3` |
| 12 | `site/src/content/docs/video.md` | Video | Screen recordings to a timestamped transcript, the ffmpeg filter chain, and the three tuning flags. | title `video.md:2`, description `video.md:3` |
| 13 | `site/src/content/docs/research/no-llm.md` | Why there is no LLM in the pipeline | An on-device model was built into the pipeline and cut the same hour. It fabricated a paragraph and silently deleted words. | title `research/no-llm.md:2`, description `research/no-llm.md:3` |
| 14 | `site/src/content/docs/research/pdf-pipeline.md` | 'PDF knowledge-base pipeline notes (pasted by Ryan, 2026-09-12, external source)' | 'External PDF knowledge-base pipeline notes, and which parts of them cheapshot took.' | title `research/pdf-pipeline.md:2`, description `research/pdf-pipeline.md:3`, body horizontal rule `research/pdf-pipeline.md:10` |
| 15 | `site/src/content/docs/research/structured-output.md` | 'Document-structuring frameworks vs plain OCR lines (Fable research agent, 2026-09-12)' | 'Why plain text stayed the payload: document structuring frameworks measured against plain OCR lines.' | title `research/structured-output.md:2`, description `research/structured-output.md:3` |
| 16 | `site/src/content/docs/research/video-frames.md` | 'Video frame extraction: ffmpeg skill review and AVFoundation path (Opus research agent, 2026-09-12)' | 'How video frames get chosen: the ffmpeg skill review, the AVFoundation path, and the -fps_mode vfr bug.' | title `research/video-frames.md:2`, description `research/video-frames.md:3` |

Sidebar membership for pages 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12 and 13 to 16 is set in `site/astro.config.mjs:32-51` (sidebar labels come from translation keys through `label()`, not from page titles); `index.mdx` is the splash page and has no sidebar entry there.

## Missing or odd frontmatter

- No missing `title`. Every page has one at line 2 (`site/src/content/docs/claude-code.md:2` and every other page, closing delimiter at line 4, `index.mdx:20` for the splash page).
- No missing `description`. Every page has one at line 3 (`site/src/content/docs/claude-code.md:3` and every other page).
- Odd, but required: the three research titles at `research/pdf-pipeline.md:2`, `research/structured-output.md:2` and `research/video-frames.md:2` are single-quoted, as are their descriptions at line 3. Only the `video-frames.md` title and the `structured-output.md` and `video-frames.md` descriptions contain a colon and need the quotes in YAML; on the other three values the quotes are harmless. Their title lines run 88, 94 and 108 characters, long for a Starlight sidebar label, but they render as page titles, not sidebar labels.
- Odd, but harmless: `research/pdf-pipeline.md:10` is a `---` horizontal rule in the body. A naive frontmatter scan will read it as a second close, but the real frontmatter closes at `research/pdf-pipeline.md:4`.
- Odd, expected for the homepage: `index.mdx:4` sets `template: splash` and `index.mdx:5` starts a `hero:` block. No other page sets either key.
- Consistent: no page sets `draft`, `sidebar`, `slug`, `head`, `editUrl`, `lastUpdated`, `tableOfContents`, `banner` or `pagefind` in its own frontmatter. Ordering and labels come from `site/astro.config.mjs:32-51`.

## Follow-ups

1. Nothing to fix in frontmatter. Every page has both required fields.
2. Optional: shorten the three long research titles at `research/pdf-pipeline.md:2`, `research/structured-output.md:2` and `research/video-frames.md:2` so they read as page titles rather than notes. Keep the quoting on any value that contains a colon (today the `video-frames.md` title and the `structured-output.md` and `video-frames.md` descriptions).
3. Optional: confirm `site/astro.config.mjs:32-51` still lists every non-index page if a page is added later; the loader at `site/src/content.config.ts:15` publishes any matching file whether or not it is in the sidebar.
4. If a translated folder such as `site/src/content/docs/es/` is added, the loader excludes it until `site/i18n.mjs:247` turns that language on; those files will then need their own `title` and `description`.
