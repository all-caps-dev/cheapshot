# Docs check: internal links in README.md and docs/*.md (CHE-643)

Advisory only. No source file was changed; this file is the only write. Built
against origin/main a63fa96d (2026-12-07); line numbers corrected in review
to the current tree origin/main e5a2ec19, where PR #230 rewrote the README lead
and moved its links down 11 lines. Every claim below was rechecked at e5a2ec19. Scope is the top-level
`README.md` plus the four top-level `docs/*.md` files (`credits.md`,
`product-brief.md`, `release.md`, `release-phase3.md`). Markdown under
`docs/analysis/`, `docs/research/`, `docs/measurements/` and `docs/superpowers/`
is out of scope for this pass.

Method: every `[text](target)` in the five files was listed and sorted by
whether the target is absolute (starts `http`) or relative. Every repo-relative
path written in a code span or prose was then resolved against the tree with
`test -e` and `ls`. No network was used, so an absolute link is counted as
present without checking that the remote page still answers.

## Summary

The five in-scope files hold 68 markdown links. Sixty-seven are absolute
`https` links; exactly one is a relative link, `[LICENSE](LICENSE)` at
`README.md:100`, and its target exists. So there are zero broken markdown links
in scope.

TLDR: the only real markdown link that points inside the repo is the LICENSE
link in the README, and it works.

A markdown-only scan is thin, so the check was widened to repo-relative paths
written in code spans and prose, which is what a reader clicks or runs next.
Twenty-six distinct repo paths resolve to real files or folders, cited below.
Three target groups do not exist, all in the dated 2026-09-12 sections of
`docs/product-brief.md`: the pre-split `cheapshot.swift` file, cited throughout
the code-audit appendix (`product-brief.md:75-93`) and also named at
`product-brief.md:64` (the plan to split it) and `product-brief.md:144-145` (the
build step in the distribution appendix), and the `tests/cases` and
`tests/expected` folders (`product-brief.md:87`). They
are stale references, not missing content: the code moved to
`Sources/CheapshotCore` and `Sources/CheapshotCLI`, and the golden suite moved
to `Tests/CheapshotPortableTests/Golden/`.

TLDR: no live doc points at a missing file; the only misses are old 2026-09-12
paths that the Swift package split left behind.

Two further references are real but sit outside this repo, so they are noted
rather than counted: `Formula/cheapshot.rb` at `docs/product-brief.md:104` lives
in the `all-caps-dev/homebrew-tap` repo, and the consumer-side paths at
`docs/product-brief.md:209` and `docs/product-brief.md:210` (`.cursor/mcp.json`,
`.cursor/rules`, `~/.codex/config.toml`, `AGENTS.md`) belong to the host project
that installs cheapshot.

## Links checked

Relative markdown links (the literal reading of "relative link"):

| Source | Target | Target exists |
|---|---|---|
| README.md:100 | `LICENSE` | yes |

All other 67 markdown links start with `https` and are therefore absolute:
`README.md:3`, `README.md:65`, `README.md:73`, and the 64 links in
`docs/credits.md:7-64`. `docs/product-brief.md`, `docs/release.md` and
`docs/release-phase3.md` contain no markdown links; their URLs are written bare.

Repo-relative paths in code spans and prose, each resolved against the tree.
Citations are the lines that name the path.

| Path as written | Cited at | Resolves to | Exists |
|---|---|---|---|
| `LICENSE` | README.md:100 | `LICENSE` | yes |
| `README.md` | docs/release-phase3.md:22 | `README.md` | yes |
| `scripts/docling-save` | README.md:73, docs/credits.md:13 | `scripts/docling-save` | yes |
| `docs/research/` | docs/credits.md:66 | `docs/research/` | yes |
| `Makefile` | docs/product-brief.md:45 | `Makefile` | yes |
| `Package.swift` | docs/product-brief.md:80, docs/product-brief.md:90 | `Package.swift` | yes |
| `README.md:21` | docs/product-brief.md:80 | `README.md` | yes (line 21 exists; see the note under Broken links) |
| `.github/workflows/release.yml` | docs/product-brief.md:53, docs/product-brief.md:133, docs/release.md:122 (`release.yml`) | `.github/workflows/release.yml` | yes |
| `CHANGELOG.md` | docs/release.md:29 | `CHANGELOG.md` | yes |
| `scripts/render-formula.sh` | docs/release.md:31 | `scripts/render-formula.sh` | yes |
| `packaging/homebrew/cheapshot.rb` | docs/release.md:31, docs/release.md:86, docs/release.md:124 | `packaging/homebrew/cheapshot.rb` | yes |
| `scripts/check-plugin.sh` | docs/release.md:35 | `scripts/check-plugin.sh` | yes |
| `plugin/.mcp.json` | README.md:20, docs/release.md:35, docs/release.md:37, docs/release-phase3.md:22 | `plugin/.mcp.json` | yes |
| `mcp/package.json` | docs/release.md:35, docs/release.md:37, docs/release.md:38, docs/release-phase3.md:7, docs/release-phase3.md:22, docs/release-phase3.md:57 | `mcp/package.json` | yes |
| `mcp/package-lock.json` | docs/release.md:37 | `mcp/package-lock.json` | yes |
| `plugin/.claude-plugin/plugin.json` | docs/release.md:37, docs/release-phase3.md:7, docs/release-phase3.md:57 | `plugin/.claude-plugin/plugin.json` | yes |
| `.claude-plugin/marketplace.json` | docs/release.md:37, docs/release-phase3.md:57 | `.claude-plugin/marketplace.json` | yes |
| `mcp/README.md` | docs/release.md:37, docs/release-phase3.md:22 | `mcp/README.md` | yes |
| `site/src/content/docs/mcp.md` | docs/release.md:37, docs/release-phase3.md:22 | `site/src/content/docs/mcp.md` | yes |
| `npm-publish.yml` | docs/release.md:38, docs/release.md:39 | `.github/workflows/npm-publish.yml` | yes |
| `mcp/` | docs/release.md:40, docs/release-phase3.md:57 | `mcp/` | yes |
| `scripts/check-phase2.sh` | docs/release.md:43 | `scripts/check-phase2.sh` | yes |
| `site/**` | docs/release.md:48 | `site/` | yes |
| `pages.yml` | docs/release.md:48 | `.github/workflows/pages.yml` | yes |
| `scripts/check-phase3.sh` | docs/release-phase3.md:6 | `scripts/check-phase3.sh` | yes |
| `scripts/cheapshot-statusline.sh` | docs/release-phase3.md:46, docs/release-phase3.md:48 | `plugin/scripts/cheapshot-statusline.sh` | yes |

## Broken links

Three target groups do not exist. All three are in dated 2026-09-12 sections
written before the Swift package split: the code-audit appendix
(`docs/product-brief.md:75-93`) holds all three, and `cheapshot.swift` is also
named at `docs/product-brief.md:64` and `docs/product-brief.md:144-145`.

1. **`cheapshot.swift` (missing file).** Cited at `docs/product-brief.md:81`
   (`cheapshot.swift:35`), and named as the implied target of every bare
   `:NNN` line citation in that appendix: `docs/product-brief.md:82` (`:464`,
   `:437`), `docs/product-brief.md:83` (`:324-345`, `:405-413`),
   `docs/product-brief.md:84` (`:355`, `:385`, `:376`),
   `docs/product-brief.md:85` (`:257`, `:248`, `:263`, `:402`),
   `docs/product-brief.md:86` (`:31`, `:126`),
   `docs/product-brief.md:87` (`:315`) and `docs/product-brief.md:90` (`:124`).
   Outside that appendix the file is named outright, not as a bare `:NNN`, at
   `docs/product-brief.md:144` and `docs/product-brief.md:145` (the `swiftc`
   build lines in the distribution appendix's release workflow) and at
   `docs/product-brief.md:64` (the plan to split it); inside it, also at
   `docs/product-brief.md:75` (the appendix title). The source now lives in `Sources/CheapshotCore/` and
   `Sources/CheapshotCLI/`, so no single file carries those line numbers any
   more.

2. **`tests/cases/*.txt` (missing folder).** Cited at
   `docs/product-brief.md:87`. The real folder is
   `Tests/CheapshotPortableTests/Golden/cases/`, which holds the numbered case
   files (`01-aws-key.txt` and others).

3. **`tests/expected/*.txt` (missing folder).** Cited at
   `docs/product-brief.md:87`. The real folder is
   `Tests/CheapshotPortableTests/Golden/expected/`, holding the matching
   expected outputs.

Not broken, but worth knowing:

- `README.md:21` at `docs/product-brief.md:80` resolves: `README.md` exists and
  has 100 lines, so line 21 exists. The citation is historical, though: at e5a2ec19 line 21 is a blank line after the plugin bullets and line 22 is
  the "OCR text enters the agent's context as data" paragraph. The build steps
  the audit was about are now the Install block at `README.md:34-39`, with
  `make` (universal binary, macOS 13 or newer) at `README.md:37`. At a63fa96d the same line was a Warm-up
  bullet; the README line numbers move with every lead edit.
- `Formula/cheapshot.rb` at `docs/product-brief.md:104` is in the separate
  `all-caps-dev/homebrew-tap` repo, so it is not expected in this tree.

## Follow-ups

1. **Add a note to the code-audit appendix that it predates the package split.**
   `docs/product-brief.md:75` opens the appendix. One line saying
   `cheapshot.swift` became `Sources/CheapshotCore/` plus `Sources/CheapshotCLI/`
   would make every bare `:NNN` citation at `docs/product-brief.md:81-90` read
   as historical rather than broken. That note does not reach the two
   `swiftc -O cheapshot.swift` lines at `docs/product-brief.md:144-145`, which
   sit in the distribution appendix; they need their own one-line note (the
   live build is `make`, `Makefile:12`) or a repoint to `make build`.

2. **Repoint the golden-suite paths at `docs/product-brief.md:87`.** Change
   `tests/cases/*.txt -> tests/expected/*.txt` to
   `Tests/CheapshotPortableTests/Golden/cases/` and
   `Tests/CheapshotPortableTests/Golden/expected/`, which exist.

3. **Optionally spell the workflow paths in full.** `docs/release.md:122` writes
   `release.yml`, `docs/release.md:38-39` write `npm-publish.yml`, and
   `docs/release.md:48` writes `pages.yml`; each resolves only by convention to
   `.github/workflows/`. A reader running `test -e release.yml` from the repo
   root gets a miss. The full path costs nothing and survives a copy-paste.

4. **No change needed for the one relative markdown link.** `README.md:100`
   points at `LICENSE` and the file exists. The 67 absolute links in
   `README.md` and `docs/credits.md` were counted as present without an online
   check; a later pass with network access could confirm the remote pages.

5. **Out-of-scope markdown is unchecked.** `docs/analysis/`, `docs/research/`,
   `docs/measurements/` and `docs/superpowers/` hold roughly 180 more markdown
   files (for example `docs/analysis/docs-check-readme-cli.md`). The same scan
   could be run there if the card widens.
