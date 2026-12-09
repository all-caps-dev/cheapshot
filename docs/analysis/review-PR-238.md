# Review: PR #238, the 21 inventory docs (advisory)

Advisory review of the merged docs PR #238 (`a9acd544`, 2026-12-07, 21 files, 2875 insertions).
Read-only pass: 24 `file:line` citations in 9 of the 21 docs were re-checked against
this branch's base, `origin/main` `2fa5326` (#256, #258, #259, #260 and #261 on top of `df614ee7`). Nothing but this file changed.

## Summary

- 9 of 24 citations are still true at the exact line. 11 moved by a small, uniform shift.
  4 are wrong: two in `scripts-inventory.md` (a stale count and a stale fact), one in
  `inventory-version-strings.md` (all three version numbers are a release behind), and the
  README drift note in `exit-codes-inventory.md` (#256 fixed the README line it flags).
- Every shift traces to a commit that landed after the PR: `82cee516` (#241) pushed
  `Sources/CheapshotCLI/Runner.swift` +7 from its line 34 and `Output.swift` +1; `df614ee7`
  (#264) pushed `.github/workflows/ci.yml` +23 to +38 and `scripts/check-workflows.sh` +20;
  `c5c7429f` (#265) pushed `Tests/CheapshotCoreTests/PDFSourceTests.swift` +1; `ddfbbda4` (#266)
  pushed `Tests/CheapshotCLITests/VisionWarmUp.swift` +7 near its top; `01c11e1` (#258) pushed
  `Sources/CheapshotPortable/Redaction/Rule.swift` +52 after its line 197; `69b22d4` (#256) rewrote `README.md:53`.
- The two `scripts-inventory.md` wrong rows come from `81e0e645` (#235), which added
  `scripts/sign-local.sh` and a `make sign` target, and `df614ee7` (#264), which added
  `scripts/vision-lock.sh` and grew `check-workflows.sh`. The version-strings row comes from the
  0.7.0 release merges (`7baf5ea3`, `ae0dfaba`).
- Most of the drift is line-number drift, the cheapest kind to fix: same claim, new number. The
  version inventory is the exception: its line anchors hold but every value it records is stale.

## What changed

After `a9acd544`, besides docs-only merges, the 0.7.0 release merges (`7baf5ea3`, `14aabec8`,
`ae0dfaba`) bumped the version strings, and five code commits landed:

| Commit | Touches that move a citation | Effect on the 21 docs |
| --- | --- | --- |
| `82cee516` (#241) | `Sources/CheapshotCLI/Runner.swift` (+7 at line 34), `Sources/CheapshotCLI/Output.swift` (+1), `Tests/CheapshotCLITests/RunnerTests.swift` | `exit-codes-inventory.md` and `env-var-inventory.md` citations from `Runner.swift:34` on sit 7 lines low; `Output.swift:112` sits 1 low |
| `81e0e645` (#235) | `Makefile` (50 to 60 lines, new `sign` target calling `scripts/sign-local.sh`), new `scripts/sign-local.sh` | `scripts-inventory.md` file count, `Makefile:1-50` range and the "calls no script" claim are stale |
| `c5c7429f` (#265) | `Tests/CheapshotCoreTests/PDFSourceTests.swift` (+1 in `setUpWithError`) | `core-api-inventory.md`'s `PDFSourceTests.swift:597` sits 1 low |
| `ddfbbda4` (#266) | `Tests/CheapshotCLITests/VisionWarmUp.swift` (+7 above its `import`) | `package-graph.md`'s `VisionWarmUp.swift:17` (the `@testable import`) is now `:24` |
| `7baf5ea3`, `ae0dfaba` (0.7.0 release) | `Sources/CheapshotCore/Version.swift:8` to `0.7.0`, `mcp/package.json:3` to `0.1.5`, `plugin/.claude-plugin/plugin.json:4` to `0.1.6` | `inventory-version-strings.md` values are a release behind (lines unchanged) |
| `df614ee7` (#264) | `.github/workflows/ci.yml` (43 added, 5 removed), `scripts/check-workflows.sh` (+20, 426 to 446), `scripts/run-slow-suite.sh`, new `scripts/vision-lock.sh` | every `ci.yml` citation after line 50 moved; `check-workflows.sh:421-425` is now `441-445`; the 426 line count and the 32-file count are stale |
| `01c11e1` (#258) | `Sources/CheapshotPortable/Redaction/Rule.swift` (+52 after line 197) | `measurements-digest.md` `Rule.swift` cites from `:198` on moved |
| `69b22d4` (#256) | `README.md` (line 53 rewritten) | the `exit-codes-inventory.md` README drift note is stale |

## Citation spot checks

Verdicts are against the branch base, `origin/main` `2fa5326`. "moved" means the claim holds and only the line
number shifted.

| Doc | Claim | Cited at a9acd544 | Now on origin/main |
| --- | --- | --- | --- |
| `cli-flags-inventory.md` | `-h` and `--help` return `.help` in the parser | `Sources/CheapshotCLI/Options.swift:183` | still true, same line |
| `cli-flags-inventory.md` | `warm` is dispatched before `Options.parse` runs | `Sources/CheapshotCLI/Runner.swift:9` | still true, same line; the parse call is `:11` |
| `cli-flags-inventory.md` | `--no-text-files` is parsed, and its only parsing test goes through `CLI.run` | `Options.swift:268`, `Tests/CheapshotCLITests/RunnerTests.swift:177` | still true, both lines |
| `cli-flags-inventory.md` | 45 distinct tokens, 71 table rows (25 repeated, 1 default files row with no token) | own counts | still true: 70 token rows plus the default files row |
| `measurements-digest.md` | two built-in rules carry `rescansValues: true` | `Sources/CheapshotPortable/Redaction/Rule.swift:327`, `:387` | moved (+52, #258): now `:379`, `:439` |
| `env-var-inventory.md` | the README names `$CHEAPSHOT_RULES` but not the deny-on-broken-file rule | `README.md:16` | still true, same line |
| `env-var-inventory.md` | `CHEAPSHOT_HOME` is read as the ledger base | `Sources/CheapshotPortable/Ledger/Ledger.swift:181`, `:212` | still true, both lines |
| `env-var-inventory.md` | `CHEAPSHOT_ALLOW_RAW` needs exactly `1`, else `raw: true` is refused | `mcp/src/args.ts:28`, `:32`, `:39` | still true, all three lines |
| `env-var-inventory.md` | a person's own runs honour a rules file's switches | `Sources/CheapshotCLI/Runner.swift:97` | moved, now `:104` (`defaultTogglePolicy`), 7 low |
| `exit-codes-inventory.md` | `warm`: 0 success, 2 any argument, 3 failed warm-up | `Sources/CheapshotCLI/Warm.swift:20`, `:18`, `:21` | still true, all three lines |
| `exit-codes-inventory.md` | the four code meanings and the `--pages` usage error are pinned in the README | `README.md:53`, `README.md:73` | wrong: the lines hold, but #256 rewrote `:53`, which now lists `--clipboard`, `redact` and `warm` under code 3, so the doc's drift note is stale |
| `exit-codes-inventory.md` | an unreadable and an empty `--newest` folder both exit 1 | `Runner.swift:60`, `:66` | moved, now `:67`, `:73` (7 low) |
| `exit-codes-inventory.md` | the `--json` result is built before the clipboard write, and the plain-lane emit failure never touches the clipboard | `Runner.swift:956-959`, `:960`, `:964`, `:969-971`, `:974` | moved, now `:963-966`, `:967`, `:971`, `:976-978`, `:981` (7 low) |
| `exit-codes-inventory.md` | the built-in usage text's EXIT CODES block lists redact and clipboard under 3 but not warm | `Sources/CheapshotCLI/Output.swift:112` | moved, `:112` is blank; the block is `:113-117`, warm's 3 is on `:48` |
| `workflows-inventory.md` | `push` ignores `site/**`, workflow-level `contents: read`, `changes` on `ubuntu-latest`, `test-core` on the `MACOS_RUNNER` expression | `ci.yml:4-6`, `:14-15`, `:22`, `:48` | still true, all four |
| `workflows-inventory.md` | `ubuntu-latest` for `test`, `checks`, `plugin-and-mcp`, and the three `test-slow-*` macOS expressions | `ci.yml:172`, `:275`, `:301`; `:107`, `:119`, `:133` | moved: now `:210`, `:313`, `:339`, and `:130`, `:147`, `:166` |
| `workflows-inventory.md` | `macos-latest` for `test-mask-e2e`, `windows-latest` for the two Windows jobs | `ci.yml:151`, `:187`, `:249` | moved: now `:189`, `:225`, `:287` |
| `workflows-inventory.md` | `run-slow-suite.sh` is called by the three slow jobs and the Windows cookie fuzz | `ci.yml:114`, `:126`, `:140`, `:272` | moved: now `:142`, `:159`, `:178`, `:310` |
| `core-api-inventory.md` | `PDFSource.renderScale` is named only in test comments | `Tests/CheapshotCoreTests/PDFSourceTests.swift:597` | moved, now `:598` (1 low, from #265) |
| `scripts-inventory.md` | the four `test-*` self-tests and `check-windows-pins.sh` run at the end of the guard | `scripts/check-workflows.sh:421-425` | moved: now `:441-445` (20 low, from #264) |
| `scripts-inventory.md` | `check-workflows.sh` is 426 lines; 32 files at the top level of `scripts/` | own counts | wrong: 446 lines and 34 files (`sign-local.sh`, `vision-lock.sh` added) |
| `scripts-inventory.md` | the Makefile (`Makefile:1-50`) calls no script | `Makefile:1-50` | wrong: the Makefile is 60 lines and its `sign` target runs `scripts/sign-local.sh` at `Makefile:49` |
| `package-graph.md` | CLI test helper imports CheapshotCore with `@testable` | `Tests/CheapshotCLITests/VisionWarmUp.swift:17` | moved: now `:24` (7 low, from #266) |
| `inventory-version-strings.md` | CLI base `0.6.6`, MCP package `0.1.4`, plugin `0.1.5` | `Sources/CheapshotCore/Version.swift:8`, `mcp/package.json:3`, `plugin/.claude-plugin/plugin.json:4` | wrong: same lines now read `0.7.0`, `0.1.5`, `0.1.6` |

## Risks

- Line-number-only anchors. 11 of the 24 checked citations moved without any claim changing, so a
  reader following a citation lands on a blank or unrelated line and may call the doc wrong when
  it is not. The cheapest fix is to re-run the numbers, not to rewrite the prose.
- Embedded counts decay faster than the rows they summarize. `scripts-inventory.md` carries three
  (`426 lines`, `32 files`, `Makefile:1-50`) and all three are now off. Counts need a stamp of the
  SHA they were taken at, which the file already does for `e5a2ec19` but not per number.
- The Makefile claim is a real content break, not a shift: `Makefile:49` now calls
  `scripts/sign-local.sh`, so "The Makefile calls no script" reads as false against the current
  tree, and `sign-local.sh` plus `vision-lock.sh` are missing from the script table.
- Two docs share one stale number and can disagree after a partial refresh:
  `workflows-inventory.md` and `scripts-inventory.md` both cite the `ci.yml` job graph, so a
  renumber should land in both in one change.
- Version inventories go stale on every release, not only on code changes:
  `inventory-version-strings.md` (and the `0.1.4` mentions in `inventory-readme-examples.md` and
  `site-pages-inventory.md`, not checked here) record numbers that the 0.7.0 merges changed.
- Coverage limit of this review: 9 of 21 docs, 24 citations. `inventory-cli-test-cases.md` (504
  lines, the densest citation load) and the `inventory-site-*`, `inventory-fake-bins`,
  `inventory-external-binaries`, `inventory-plugin-tests`, `inventory-mcp-src`,
  `mcp-tools-inventory`, `inventory-packaging` and `plugin-hooks-inventory` docs were not sampled.
  Their shift is likely the same, but unverified here.

## Follow-ups

Docs with at least one moved or wrong citation, so one refresh card each:

1. `docs/analysis/scripts-inventory.md`: two wrong rows (`426 lines` to `446`, `32 files` to `34`,
   the `Makefile:1-50` range and the "calls no script" claim, `:49` now runs `sign-local.sh`), plus
   `check-workflows.sh:421-425` to `:441-445`. Add `sign-local.sh` and `vision-lock.sh` rows.
2. `docs/analysis/workflows-inventory.md`: every `ci.yml` citation after `:48` moved by +23 to +38
   (`:107`, `:119`, `:133`, `:151`, `:172`, `:187`, `:249`, `:275`, `:301`, the `:104-140` range,
   `:200`, `:202`, `:232` and `:264`; the slow-suite calls in the table, `:114`, `:126`, `:140` and
   `:272`, sit inside or beside those). Renumber from the current file.
3. `docs/analysis/exit-codes-inventory.md`: all `Runner.swift` citations from line 34 on are 7 low
   (`:60`, `:66`, `:264`, `:286`, `:324`, `:336`, `:360`-`:394`, `:510`, `:525`, `:585`, `:593`,
   `:608`-`:643`, `:717`, `:737`, `:845`, `:883`-`:974`, `:1021`-`:1053`), and
   `Output.swift:112` is 1 low (`:113-117`).
4. `docs/analysis/env-var-inventory.md`: `Runner.swift:97` to `:104`, and the same +7 for
   `:336`, `:510`, `:1053`. `TMPDIR`, `PATH` and `HOME` rows carry those lines.
5. `docs/analysis/core-api-inventory.md`: `PDFSourceTests.swift:597` to `:598`, and any other
   `PDFSourceTests.swift` citation past line 9 is 1 low. Its `Version.swift:8` value is now `0.7.0`.
6. `docs/analysis/package-graph.md`: `VisionWarmUp.swift:17` to `:24`.
7. `docs/analysis/inventory-version-strings.md`: wrong values, not moved lines. Re-run the
   inventory at the current tree: CLI `0.7.0`, MCP `0.1.5`, plugin `0.1.6`, and the CHANGELOG
   and formula rows that hang off them.
8. `docs/analysis/measurements-digest.md`: `Rule.swift:327` and `:387` to `:379` and `:439`, and
   any other `Rule.swift` cite from `:198` to `:481` is +52 after #258 (+53 from old `:482` on,
   where #258 split old `:481` into two lines).
9. `docs/analysis/exit-codes-inventory.md` again: its README drift note (line 11) and any
   follow-up built on it are stale, since `README.md:53` now names `redact` and `warm` under code 3.

No refresh needed from this sample: `docs/analysis/cli-flags-inventory.md` (all checked
citations still true at the exact line).

A cheap guard for all of these: a POSIX sh script that pulls every `file:line` token out of
`docs/analysis/*.md`, prints the line at that number, and flags a mismatch against a named anchor
string. That turns a renumber into one command.
