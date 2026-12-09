# Advisory review: PR #230, lead with Claude Code, the plugin and T3 Code

Reviewed commit: `dc79cb37849d6115b2f6611ec7aac30a3cfdaff2`, "docs(readme): lead with Claude Code, the plugin and T3 Code (#230)", merged 2026-12-07 15:30:22 EST. This review was first written against origin/main `81e0e645` (#235, a later commit); every citation re-checked against the current tree, origin/main `8146e124`.

Scope: advisory only, it ships nothing. This is a static read of the merged diff (`git show dc79cb37`), the plugin and MCP sources, the site docs and the check scripts; no source file was changed and no Swift test was run. The change is 29 insertions and 29 deletions in one file, `README.md`. Every README.md line number below is the post-merge numbering at `dc79cb37`; the README at the current tree differs only at lines 20, 26 and 89, where #233 bumped `cheapshot-mcp@0.1.4` to `0.1.5`, and at line 30, where #241 replaced the `/ 750` token estimate with the 28 px patch rule; the file is still 100 lines, so the structure and every other line number still hold. Citations into other files are current-tree line numbers.

## Summary

The commit is documentation only. It reorders `README.md` so Claude Code and the plugin come first, adds a T3 Code section, and compresses the Ledger paragraphs into bullets. It changes no redaction code, so it cannot redact or mask less than main.

The new front section makes these claims, each checked against the tree:

1. The plugin does not bundle the binary, and `brew install all-caps-dev/tap/cheapshot` also installs `jq` (`README.md:15`). Holds: the formula carries `depends_on "jq"` (`packaging/homebrew/cheapshot.rb:8`), and the changelog says the tap pulls in the `jq` the hook needs (`CHANGELOG.md:162`).
2. The plugin runs a `PreToolUse` hook on `Read` that turns images and PDFs into redacted text plus a savings line (`README.md:16`). Holds: the hook matcher is `Read` (`plugin/hooks/hooks.json:3-13`), and the read hook returns the deny reason with the redacted text and savings line (`plugin/hooks/cheapshot-read.sh:2-7`).
3. Redaction is on by default, and the rules file is `--rules`, else `$CHEAPSHOT_RULES`, else `rules.json` next to the ledger, with agent reads ignoring presets and switches (`README.md:16`). Holds: that lookup order is `Sources/CheapshotCore/Pipeline/Pipeline.swift:26-32`; the hook passes `--all-rules` (`plugin/hooks/cheapshot-read.sh:938`), and so does the MCP server (`mcp/src/args.ts:48`).
4. `cheapshot allow <path>` lets the agent read pixels once, as a speed bump, not a sandbox (`README.md:17`). Holds: the allowlist is one entry per line, hash-bound and one-shot (`plugin/hooks/cheapshot-read.sh:794-810`).
5. A failed run on an image denies the Read; `CHEAPSHOT_STRICT=1` extends that to PDFs and other failures; `CHEAPSHOT_PASSTHROUGH=1` turns the hook and warm-up off (`README.md:18`). Holds: `plugin/hooks/cheapshot-read.sh:9-20`, `:241`, and `plugin/hooks/cheapshot-warm.sh:46-47`.
6. The warm-up runs at most once every 90 s, skips prompts that carry or name an image or PDF, reads only an image built into the binary, and the Read hook waits up to 20 s for it (`README.md:19`). Holds: `every=90` at `plugin/hooks/cheapshot-warm.sh:60`, the image and extension skips at `:49-54`, `cheapshot warm` at `:90`, which reads only the binary's built-in copy of `warm-up.png` (`:25-28`; the plugin's own copy at `:57` is read only by the older-binary fallback at `:94`, though `:58` exits the hook when that copy is missing, so it gates every warm-up), and `warm_wait=$((budget * 2 / 3))` at `plugin/hooks/cheapshot-read.sh:87` with `budget=30` (`:59`), which is 20 s.
7. The plugin ships a skill and an MCP server pinned to `cheapshot-mcp@0.1.4` (`README.md:20`). Holds: `plugin/skills/cheapshot/SKILL.md:1-6`, `plugin/.mcp.json:5` (`cheapshot-mcp@0.1.4` at `dc79cb37`; `0.1.5` on the current tree after #233), and the manifest's `mcpServers` pointer (`plugin/.claude-plugin/plugin.json:10`).
8. T3 Code's Claude provider runs the Claude Code harness, so the plugin's hooks, skill and MCP tools load there, and the warm-up skips T3's `[Attached image ...]` line (`README.md:24-26`). Holds in-repo for the skip: `plugin/hooks/cheapshot-warm.sh:34` and `:49`, with the test at `plugin/tests/test-warm.sh:85-89`. The harness claim itself rests on T3 Code's loader, not on this tree; the commit message says it was checked in a T3 Claude session.
9. The rest is carried over: `## Why` at `README.md:28-30`, the install block at `:32-41`, "Thirty-eight built-in rules" at `:57`, the ledger bullets at `:75-84`, and the MCP host list at `:86-92`. The rule count matches `CHANGELOG.md:62` ("`--list-rules` still counts 38 built-in rules"); the ledger path and `--via` values match `Sources/CheapshotPortable/Ledger/Ledger.swift:171-181` and `:40`; the host list matches the site's per-host sections (`site/src/content/docs/mcp.md:26`, `:49`, `:70`, `:80`).

The change is therefore accurate on every point this review could check against the tree, and it narrows nothing in redaction.

## What changed

1. **New `## Claude Code` section at the top.** The install commands are fenced at `README.md:9-13`; six bullets at `:15-20` cover the binary, the Read hook and rules lookup, the allow escape hatch, failure modes, the warm-up and the skill/MCP pairing; the injection note is kept at `:22`. The old Claude Code section sat after Ledger at `README.md:75` before the merge (`git show dc79cb37~1:README.md:75`).
2. **New `## T3 Code` section at `README.md:24-26`.** It says the Claude provider loads the plugin and points non-Claude providers at the standalone server, `npx -y cheapshot-mcp@0.1.4` (`README.md:26`).
3. **`## Why` moved down and merged.** It now sits at `README.md:28-30`; the separate one-line "Apple Vision framework. No network. No API cost. macOS only." paragraph was folded into the same paragraph (`README.md:30`).
4. **Install section reshaped at `README.md:32-41`.** The brew line stays at `:35`, the source build is behind a `# or from source:` comment at `:36`, and the Xcode note now says "Needs Xcode to build from source" (`README.md:41`).
5. **Redaction example inlined.** The fenced `cheapshot --rules my-rules.json shot.png` block is gone; the example now sits inside the sentence at `README.md:57`, which is how the file stays under the 100-line cap (`scripts/check-readme.sh:4`).
6. **Ledger paragraphs turned into three bullets** at `README.md:82-84` (where, who asked, before you count money), with the same facts as the old prose.
7. **MCP host list widened** at `README.md:92` to name Cursor, Cline, Codex CLI, OpenCode, pi, oh-my-pi, Claude Desktop and non-Claude providers in T3 Code, and to say the Claude Code plugin already carries the server entry.
8. **Line count unchanged.** `README.md` is 100 lines at `dc79cb37` (`git show dc79cb37:README.md | wc -l` = 100), exactly the cap in `scripts/check-readme.sh:4`.

## Risks

1. **The README now sits exactly at its 100-line cap.** `scripts/check-readme.sh:4` fails above 100, and the merged file is exactly 100. The next addition needs a removal, which the PR itself had to do by inlining the redaction example (`README.md:57`). Low, but it is a standing constraint on every future README edit.
2. **Three version pins in the README have no check.** `README.md:20`, `:26` and `:89` all carry `cheapshot-mcp@0.1.4` at the merge. `scripts/check-plugin.sh:60-62` enforces only that `plugin/.mcp.json:5` equals `mcp/package.json`'s version; nothing compares the README. #233 later bumped all three to `0.1.5` by hand, which shows the pins are live and easy to miss. `docs/analysis/inventory-version-strings.md:87` already lists `README.md:26` as a version string to update. Low: a stale pin installs an older, still-published server.
3. **The T3 Code harness claim is not provable from this repo.** `README.md:26` says T3 Code's Claude provider runs the Claude Code harness and loads the plugin's hooks, skill and MCP tools. The only in-repo evidence is that the warm hook recognizes T3's attachment line (`plugin/hooks/cheapshot-warm.sh:34`, `plugin/tests/test-warm.sh:85-89`); the rest is T3 Code's loader. The commit message records that it was checked in a T3 Claude session. Low, and worth re-checking if T3 changes its plugin loading.
4. **The non-Claude T3 route reads as more automatic than it is.** `README.md:26` sends a non-Claude provider to the standalone MCP server, which exposes tools but does not intercept `Read`; only the Claude provider gets the automatic hook. The sentence is correct, but a reader skimming it may expect the same interception everywhere. Wording risk, low.
5. **The brew line is duplicated.** `README.md:10` and `:35` both run `brew install all-caps-dev/tap/cheapshot`; `scripts/check-readme.sh:9` only needs one, so the two can drift in wording or flags. Low.
6. **Prose numbers have no check.** The 90 s and 20 s figures at `README.md:19` restate constants in `plugin/hooks/cheapshot-warm.sh:60` and `plugin/hooks/cheapshot-read.sh:87`; if either changes, the README goes stale with nothing failing. Same for "Thirty-eight built-in rules" at `README.md:57`, which matches `CHANGELOG.md:62` today. Low.
7. **The new section is not in the required-section list.** `scripts/check-readme.sh:6` requires `## Install`, `## Use`, `## Redaction`, `## Video`, `## PDF`, `## Ledger`, `## Claude Code`, `## MCP`, `## Docs` and `## License`, but not `## T3 Code` (`README.md:24`). It can be renamed or deleted without a failing check. Low.
8. **One factual claim this review could not test by running code:** the exact `[Attached image ...]` shape T3 Code emits. The hook matches the prefix `[Attached image` (`plugin/hooks/cheapshot-warm.sh:49`), and the test feeds `[Attached image "shot.png" is saved at: /tmp/shot.png]` (`plugin/tests/test-warm.sh:87`). The README's `[Attached image ...]` wording matches both. Low.

## Test coverage

This is a docs-only change, so it adds no unit tests. The checks that do apply to it:

1. **`scripts/check-readme.sh`** covers the 100-line cap (`scripts/check-readme.sh:4`), the docs-site link (`:5`), the required section list including `## Claude Code` (`:6`), the brew line (`:9`), the exit-code line (`:10`), image alt text (`:11`), the injection note (`:12`) and the plugin install line (`:13`). CI runs it in the `checks` job at `.github/workflows/ci.yml:284`. Measured in this review on the current tree: `ok: README 100 lines`.
2. **CI treats `README.md` as code** (`scripts/ci-changes.sh:23`), so the macOS test jobs run for this PR. `testRepoTextSweep` reads `README.md` and `CHANGELOG.md`, runs both the live and frozen redactors over every line, and fails if a line whose output changed lacks the word `cookie`, `curl` or a `-b` flag (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:407-434`). The sweep passes only if the live and frozen redactors give the same output on every added README line: these lines carry no `cookie`, `curl` or `-b` cue, so any difference on them would fail the test rather than be exempt. This review did not run the test; the PR's own `test-core` CI job, which runs `testRepoTextSweep` because README.md counts as code, passed on #230.
3. **`scripts/check-plugin.sh`** proves the plugin's MCP pin equals `mcp/package.json` (`scripts/check-plugin.sh:60-62`), which the README's pin mirrors but is not itself checked.

Gaps:

1. No check compares the three README pins (`README.md:20`, `:26`, `:89`) with `mcp/package.json`.
2. No check asserts the `## T3 Code` section exists (`scripts/check-readme.sh:6`).
3. No check asserts the 38-rule count (`README.md:57`) or the 90 s and 20 s figures (`README.md:19`) against the code.
4. No README link check. `scripts/check-readme.sh:5` only greps for the docs-site URL; the inline links at `README.md:3`, `:65`, `:73` and `:96` are not followed. The site has its own link check, but it does not cover the README.

## Follow-ups

1. Extend `scripts/check-plugin.sh` (or add a small check) to assert `README.md:20`, `:26` and `:89` carry `cheapshot-mcp@$(mcp/package.json version)`. #233 had to bump all three by hand, so the gap is already live.
2. Add `## T3 Code` to the required-section list in `scripts/check-readme.sh:6` if the section should stay, and consider a check that the 38-rule count matches `cheapshot --list-rules`.
3. Check the warm-up numbers at `README.md:19` against `plugin/hooks/cheapshot-warm.sh:60` and `plugin/hooks/cheapshot-read.sh:87`, or drop the numbers from the prose and link the site page that owns them (`site/src/content/docs/claude-code.md:148-155`).
4. Deduplicate the brew line: keep one of `README.md:10` or `:35` and point the other at it, since `scripts/check-readme.sh:9` needs only one.
5. Align `site/src/content/docs/install.md:38`, which still says "make sure jq is installed (brew install jq)", with `README.md:15` and the formula's `depends_on "jq"` (`packaging/homebrew/cheapshot.rb:8`). The README is the more accurate page now.
6. The README is at the 100-line cap, so the next addition needs a cut. At the merge the `## Why` paragraph at `README.md:30` mostly repeated the tagline at `:3`; since #241 it carries the README's only token formula, so a line is better found elsewhere, such as the duplicate brew line in the Install block (`README.md:35`, Risk 5), than by cutting the paragraph.

## Verdict

Sound. The change is docs-only, every factual claim checked against the tree holds, and it removes nothing from redaction. The Claude Code and T3 Code sections match the hook scripts, the plugin manifest, the formula and the ledger code, and the 38-rule count matches the changelog. The real weakness is maintenance, not accuracy: three unchecked version pins, a README at its exact line cap, and prose numbers with no check. The follow-ups are small and mostly about pinning those values.
