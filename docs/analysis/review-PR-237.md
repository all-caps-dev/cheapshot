# Review: PR #237 (docs checks of packaging, plugin, release, site, links and check scripts)

Advisory review of the 16 docs merged in PR #237 (merge commit `b56d784f`). Read-only: only this file is new, no other file changed. Each merged doc gives file:line citations for a source it checked. This review spot-checks those citations against this branch's base (`origin/main` `2fa5326`, which adds #256, #258, #259, #260 and #261 to `df614ee7`) and records whether each still holds, has moved, or is now wrong.

## Summary

- PR #237 landed 16 docs under `docs/analysis/`. They are checks against `Package.swift`, the Homebrew packaging files, the Makefile, the plugin manifest, `docs/credits.md`, color pairs, release notes and the link and check scripts.
- The docs were authored at trees `a63fa96d`, `6f0ac742` and `e5a2ec19`. Since then `origin/main` gained the 0.7.0 release (plus a `0.7.1 (unreleased)` heading), the cheapshot-mcp 0.1.5 and plugin 0.1.6 bumps (ae0dfaba) a `sign` Makefile target (81e0e645) and #256's doc edits (69b22d4), so two classes of drift show up: `CHANGELOG.md` heading lines shifted by +11, and `ci.yml`, `Makefile`, `docs/release.md`, `docs/credits.md` and `scripts/check-formula.sh` line anchors shifted because lines were inserted.
- Scope: 19 checks across 6 of the 16 docs: 8 true, 7 moved, 4 wrong. Most of the drift is line anchors, which is expected for dated check docs; the 4 wrong rows are stale values (the Makefile target count and three plugin-manifest version reads).
- Not sampled here (10 docs): `docs-check-internal-links.md`, `docs-check-mcp-publish.md`, `docs-check-pages.md`, `docs-check-product-brief.md`, `docs-check-release-docs.md`, `docs-check-release.md`, `docs-check-research.md`, `docs-check-skill-flags.md`, `docs-check-superpowers.md` and `review-check-scripts.md`.
- One value-level change to flag: the MCP package moved from `0.1.4` to `0.1.5` (in both `mcp/package.json:3` and `plugin/.mcp.json:5`) and the plugin from `0.1.5` to `0.1.6` (`plugin/.claude-plugin/plugin.json:4`, `.claude-plugin/marketplace.json:12`), so `docs-check-plugin-manifest.md` now reads one version behind on all four lines.

## What changed

- `CHANGELOG.md`: the `## Unreleased` section that already sat above the four the docs describe became `## 0.7.0 (2026-12-08)` and took its last entries, and a new `## 0.7.1 (unreleased)` section went above it; together they push every prior heading down 11 lines.
- `Makefile`: a `sign` target was added, so it now declares seven phony targets (`all build check sign test install clean`), not the six `docs-check-makefile.md` lists.
- `mcp/package.json` and `plugin/.mcp.json`: the cheapshot-mcp version and pin are now `0.1.5`; `plugin/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`: the plugin version is now `0.1.6` (ae0dfaba).
- No source file was edited by this review. The merged docs were left as written; this file only records the recheck.

## Citation spot checks

Verdict legend: "true" = line and value both match the current tree; "moved" = the fact holds but the cited line number shifted; "wrong" = the value at that anchor changed. Cited line is the number in the merged doc; current line is what the branch base `2fa5326` shows.

| Doc | Claim (as written) | Cited file:line | Current | Verdict |
|---|---|---|---|---|
| docs-check-changelog-tags | `## 0.6.6 (2026-11-30)` heading | CHANGELOG.md:147 | CHANGELOG.md:158 | moved (+11, date still 2026-11-30) |
| docs-check-changelog-tags | `## 0.5.0 (2026-11-04)` heading | CHANGELOG.md:275 | CHANGELOG.md:286 | moved (+11) |
| docs-check-changelog-tags | "there is no 0.6.1 release" line | CHANGELOG.md:183 | CHANGELOG.md:194 | moved (+11, wording same) |
| docs-check-changelog-tags | runbook "Nothing checks this date against the tag" | docs/release.md:29 | docs/release.md:41 | moved (+12; #256 reworded it to "nothing checks the CHANGELOG date against the tag") |
| docs-check-credits | Vision is a linked framework | Package.swift:27 | Package.swift:27 | true |
| docs-check-credits | `@modelcontextprotocol/sdk` `^1.30.0` | mcp/package.json:19 | mcp/package.json:19 | true |
| docs-check-credits | `lucode-starlight` 1.0.0 in the Docs site list | docs/credits.md:25 | docs/credits.md:31 | moved (+6) |
| docs-check-homebrew | formula url is a real v0.6.6 release URL | packaging/homebrew/cheapshot.rb:4 | cheapshot.rb:4 | true |
| docs-check-homebrew | tap job skips prerelease tags (`-` in name) | release.yml:121 | release.yml:121 | true |
| docs-check-homebrew | `CHEAPSHOT_BREW_STYLE_OPTIONAL` set only on self-hosted | ci.yml:74 | ci.yml:97 | moved |
| docs-check-makefile | six targets, `all` defined at Makefile:12 | Makefile:12 | Makefile:15 (now 7 targets, `sign` added) | wrong |
| docs-check-makefile | `make` (universal binary line) | README.md:37 | README.md:37 | true |
| docs-check-makefile | CI splits slow suites via `swift test --skip` | ci.yml:63 | ci.yml:86 | moved |
| docs-check-plugin-manifest | `PreToolUse` + `matcher: Read` | plugin/hooks/hooks.json:3 and :5 | hooks.json:3 and :5 | true |
| docs-check-plugin-manifest | `.mcp.json` pins `cheapshot-mcp@0.1.4` | plugin/.mcp.json:5 | plugin/.mcp.json:5 (now `@0.1.5`) | wrong (value) |
| docs-check-plugin-manifest | `mcp/package.json` version is `0.1.4` | mcp/package.json:3 | mcp/package.json:3 (now `0.1.5`) | wrong (value) |
| docs-check-plugin-manifest | plugin and marketplace both say `0.1.5` | plugin/.claude-plugin/plugin.json:4, .claude-plugin/marketplace.json:12 | same lines, now `0.1.6` | wrong (value) |
| docs-check-site-contrast | AA floor 4.5:1, AAA 7:1 at the printf | scripts/contrast-ratio.sh:73 | scripts/contrast-ratio.sh:73 | true |
| docs-check-site-contrast | light oklch pair recorded | docs/site-colors.txt:4 | docs/site-colors.txt:4 | true |

## Risks

- The four version reads in `docs-check-plugin-manifest.md` (`0.1.4` for the MCP package and pin, `0.1.5` for the plugin) and the `docs-check-makefile.md` target count (below) are the value mismatches found in the 6 sampled docs. Low impact: the doc's point still holds (the `.mcp.json` pin equals the current MCP release, and the plugin is versioned apart from it), and the line anchors are still correct; only the numbers are one release behind.
- The `CHANGELOG.md` +11 shift is mechanical and affects every inline anchor in `docs-check-changelog-tags.md`. The facts (dates, tag types, the four released sections) are unchanged, so only the pointer moves.
- `docs-check-makefile.md`'s "six targets" count is now stale; `sign` was added. The per-target descriptions still match, just at new line numbers.
- `ci.yml` anchors in the homebrew and makefile docs moved (insertions above the test job). The skip list, `make build check` and the self-hosted flag all still exist, only at higher line numbers.

## Follow-ups

Docs with a moved or wrong citation, named for a refresh pass:

1. `docs-check-changelog-tags.md`: bump the `CHANGELOG.md` heading anchors by +11 (147 to 158, 179 to 190, 247 to 258, 275 to 286) and the inline ones (`:151` to `:162`, `:181` to `:192`, `:183` to `:194`, `:235` to `:246`, `:249` to `:260`, `:277` to `:288`). `docs/release.md` anchors `:5` to `:25` hold; `:27` is now `:39`, and `:29` and `:31` are now `:41` and `:43`, both reworded by #256.
2. `docs-check-makefile.md`: change the target count to seven (add `sign`), and re-anchor `Makefile` (12 to 15, 18 to 21, 33 to 36, 39 to 42, 42/43 to 52/53, 45 to 55, 49/50 to 59/60; `Makefile:2` did not move) and `ci.yml` (63 to 86, 70 to 93, 104 to 127, 156 to 194).
3. `docs-check-homebrew.md`: re-anchor `ci.yml:74` to 97 (`ci.yml:48`, the runner expression, did not move); `cheapshot.rb`, `release.yml` and `render-formula.sh` anchors still hold; `scripts/check-formula.sh` anchors `:4` and `:8` hold, every later one is 32 higher (35 higher from `:37` on) after #256 (for example `:11` to `:43`, `:27-35` to `:59-67`, `:38` to `:73`).
4. `docs-check-plugin-manifest.md`: update the MCP version from `0.1.4` to `0.1.5` at the `mcp/package.json:3`, `plugin/.mcp.json:5` cites, the plugin version from `0.1.5` to `0.1.6` at `plugin/.claude-plugin/plugin.json:4` and `.claude-plugin/marketplace.json:12`, and the related Mismatch 1, Mismatch 4 and Follow-up 1 text; the `hooks.json` and `package.json` line anchors hold.

5. `docs-check-credits.md`: #256 added six lines after `docs/credits.md:9` and two after `:34`, so `:11`, `:12` and `:25` are now `:17`, `:18` and `:31`, and `:33`, `:34` are now `:39`, `:40`; `:7` to `:9` hold.

No action needed on `docs-check-site-contrast.md`: every spot-checked anchor in it still matches the branch base.
