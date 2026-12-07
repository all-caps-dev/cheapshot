# Inventory: where each version number lives (CHE-640)

Read-only inventory written at origin/main `a63fa96d`; every file:line below is as it reads in the current tree, origin/main `e5a2ec19` (the review moved the CHANGELOG, hook and fake-binary citations that #229 and #231 shifted). Sources read: `Sources/CheapshotCore/Version.swift`, `Sources/CheapshotCore/BuildInfo.swift`, `Makefile`, `mcp/package.json`, `mcp/package-lock.json`, `mcp/src/server.ts`, `plugin/.claude-plugin/plugin.json`, `plugin/.mcp.json`, `.claude-plugin/marketplace.json`, `packaging/homebrew/cheapshot.rb`, `CHANGELOG.md`, `docs/release.md`, `docs/release-phase3.md`, the plugin hooks and skill, the MCP and plugin tests, the site docs, and the CI and release workflows. No source, test or doc file was changed; this file is the only output.

## Summary

- Three independent release lines exist. The CLI base version is `0.6.6` (`Sources/CheapshotCore/Version.swift:8`), the MCP package version is `0.1.4` (`mcp/package.json:3`), and the plugin version is `0.1.5` (`plugin/.claude-plugin/plugin.json:4`).
- Each authoritative declaration agrees with its own mirrors. The CLI number matches the pinned test (`Tests/CheapshotCoreTests/VersionTests.swift:9`), the formula (`packaging/homebrew/cheapshot.rb:4`), and the latest released CHANGELOG heading (`CHANGELOG.md:147`). The MCP number matches its lockfile (`mcp/package-lock.json:3`), the plugin pin (`plugin/.mcp.json:5`), the install snippets (`README.md:89`, `mcp/README.md:16`, `site/src/content/docs/mcp.md:24`), and the publish gate (`scripts/check-plugin.sh:60`, `.github/workflows/npm-publish.yml:38`). The plugin number matches the marketplace entry (`.claude-plugin/marketplace.json:12`) and the manifest equality check (`scripts/check-plugin.sh:17`).
- The disagreements are all in documentation, not in the product declarations. `docs/release-phase3.md:7` still says the plugin manifest and MCP package are both at `0.1.0`; `docs/release.md:112` still tells a releaser to set `cheapshotVersion` to `0.5.0`; two cache-path examples still show plugin `0.1.0` (`docs/release-phase3.md:48`, `site/src/content/docs/claude-code.md:271`); and `docs/release.md:112` sits in the archived v0.5.0 steps while the live binary release order (`docs/release.md:27`) never names the version bump at all.
- Nothing in CI ties the binary version to the git tag or to the newest CHANGELOG heading. `release.yml:41` builds whatever `Sources/CheapshotCore/Version.swift:8` holds, and `docs/release.md:29` says the date is unchecked; the same gap is recorded at `docs/analysis/docs-check-release-runbook.md:10` and `docs/analysis/docs-check-release-runbook.md:53`. Nor does anything tie the thirteen `cheapshot-mcp@0.1.4` doc snippets to `mcp/package.json:3`: `scripts/check-plugin.sh:62` checks only `plugin/.mcp.json:5` (Disagreements item 10).
- The test fixtures use their own binary version, `0.6.1` (`mcp/test/fake-bin/cheapshot:17`, `plugin/tests/fake-bin/cheapshot:17`), and assert it (`mcp/test/server.test.ts:54`). That difference is deliberate, not a product disagreement.

## Version strings

### CLI

| File:line | Value | Role | Agrees with current release |
|---|---|---|---|
| `Sources/CheapshotCore/Version.swift:8` | `0.6.6` | Authoritative base version | Yes |
| `Sources/CheapshotCore/Version.swift:9` | `cheapshotBaseVersion + "+" + cheapshotBuild` | Derived runtime version | Yes |
| `Sources/CheapshotCore/Version.swift:5` | `0.5.0+157ccf4.20261029` | Example stamped version in the file's comment | Example, stale number |
| `Sources/CheapshotCore/Version.swift:7` | `0.5.0` | Same comment, semver reading of the example | Example, stale number |
| `Sources/CheapshotCore/BuildInfo.swift:3` | `""` | Build stamp, empty in the source tree | Yes |
| `Makefile:21` | `<sha>.<UTC date>[.dirty]` | Stamp written during `make build` | Yes, build metadata only |
| `Makefile:24` | `cheapshotBuild = "<stamp>"` | Temporary overwrite of `BuildInfo.swift` | Yes |
| `Tests/CheapshotCoreTests/VersionTests.swift:9` | `0.6.6` | Test pin for `cheapshotVersion` | Yes |
| `Tests/CheapshotCoreTests/VersionTests.swift:14` | `""` | Test pin for the unstamped build | Yes |
| `packaging/homebrew/cheapshot.rb:4` | `v0.6.6` in the URL and asset name | Homebrew formula source; the release replaces this url with the tag's (`scripts/render-formula.sh:17`, `scripts/render-formula.sh:21`), so the committed number is a placeholder | Yes |
| `CHANGELOG.md:147` | `## 0.6.6 (2026-11-30)` | Latest released heading | Yes |
| `CHANGELOG.md:5` | `## Unreleased` | Pending changes | Not a release number |
| `docs/release.md:31` | `v0.6.6` | Notes the formula render started at 0.6.6 | Yes |
| `docs/release.md:5` | `v0.5.0` | Status line for the archived first release | Historical |
| `docs/release.md:14` | `v0.6.0` | Release record | Historical |
| `docs/release.md:19` | `v0.6.5` | Release record | Historical |
| `docs/release.md:21` | `0.6.1`, `0.6.5` | Explains why there is no v0.6.1 tag | Historical |
| `docs/release.md:112` | `0.5.0`, `0.5.0-dev` | Step 9.1 instruction | No, stale |
| `scripts/check-phase2.sh:13` | `v0.5.0` | Greps `docs/release.md` for the v0.5.0 tag step; run by hand (`docs/release.md:43`), not in CI | Historical, pins old runbook text |
| `docs/release-phase3.md:29` | `0.1.0` | Phase 3 verify step, npm shows 0.1.0 | Historical |
| `packaging/homebrew/README.md:5` | `v0.6.5`, `v0.6.6` | Formula history | Yes |
| `plugin/hooks/cheapshot-read.sh:811` | `0.6.1` | Mask safety gate comment | Feature gate, not a declaration |
| `plugin/hooks/cheapshot-read.sh:818` | `[0, 6, 1]` | Mask safety gate comparison | Feature gate |
| `plugin/hooks/cheapshot-read.sh:919` | `0.6.5` | `--all-rules` fallback gate | Feature gate |
| `plugin/hooks/cheapshot-read.sh:1062` | `0.6.1` | Mask gate, fail closed | Feature gate |
| `plugin/skills/cheapshot/SKILL.md:39` | `0.6.1` | Says mask needs 0.6.1 or later | Feature gate |
| `plugin/skills/cheapshot/SKILL.md:49` | `0.6.0` | Older-binary guidance | Feature gate |
| `plugin/skills/cheapshot/SKILL.md:61` | `0.6.0` | `CHEAPSHOT_RULES` needs 0.6.0 | Feature gate |
| `plugin/skills/cheapshot/SKILL.md:149` | `0.6.1` | Mask safety guidance | Feature gate |
| `site/src/content/docs/use.md:169` | `0.6.0`, `0.6.0+<sha>.<date>` | Example of a dev build version | Example |
| `site/src/content/docs/use.md:184` | `"version": "0.6.0"` | Example JSON payload | Example |
| `site/src/content/docs/claude-code.md:70` | `v0.6.0` | Feature history | Historical |
| `site/src/content/docs/claude-code.md:75` | `0.6.5` | Feature history | Historical |
| `site/src/content/docs/claude-code.md:76` | `0.6.1` | Mask gate history | Historical |
| `site/src/content/docs/claude-code.md:203` | `0.6.0` | Rules lookup history | Historical |
| `site/src/content/docs/claude-code.md:205` | `0.6.5` | `--all-rules` history | Historical |
| `site/src/content/docs/claude-code.md:211` | `0.6.5` | Flag fallback history | Historical |
| `site/src/content/docs/redaction.md:90` | `0.6.5` | Cookie behavior history | Historical |
| `site/src/content/docs/redaction.md:147` | `0.6.5` | Rules file history | Historical |
| `site/src/content/docs/redaction.md:203` | `0.6.5`, `0.6.0` | Rules file history | Historical |
| `site/src/content/docs/ledger.md:26` | `0.6.0` | Ledger field history | Historical |
| `site/src/content/docs/ledger.md:33` | `0.6.5` | Ledger field history | Historical |
| `site/src/content/docs/ledger.md:38` | `0.6.0` | Ledger field history | Historical |
| `mcp/test/fake-bin/cheapshot:17` | `0.6.1` | Fixture default `FAKE_VERSION` | Fixture, not the CLI release |
| `mcp/test/fake-bin/cheapshot:31` | `0.6.1` | Fixture default value | Fixture |
| `mcp/test/fake-bin/cheapshot:109` | `0.6.1` | Fixture `--version` output | Fixture |
| `plugin/tests/fake-bin/cheapshot:17` | `0.6.1` | Fixture default `FAKE_VERSION` | Fixture |
| `plugin/tests/fake-bin/cheapshot:31` | `0.6.1` | Fixture default value | Fixture |
| `plugin/tests/fake-bin/cheapshot:109` | `0.6.1` | Fixture `--version` output | Fixture |
| `mcp/test/server.test.ts:54` | `0.6.1` | Asserts the fixture default | Fixture |
| `mcp/test/run.test.ts:146` | `0.7.0` | Synthetic binary payload | Fixture |
| `mcp/test/run.test.ts:165` | `0.6.4` | Synthetic binary payload | Fixture |
| `mcp/test/server.test.ts:365` | `0.6.5` | Synthetic binary payload | Fixture |
| `plugin/tests/test-hook.sh:1397` | `0.6.1` | Mask gate test case | Fixture |
| `plugin/tests/test-hook.sh:1405` | `0.7.0` | Mask gate test case | Fixture |

### MCP

| File:line | Value | Role | Agrees with current release |
|---|---|---|---|
| `mcp/package.json:3` | `0.1.4` | Authoritative package version | Yes |
| `mcp/package-lock.json:3` | `0.1.4` | Lockfile root version | Yes |
| `mcp/package-lock.json:9` | `0.1.4` | Lockfile package version | Yes |
| `mcp/src/server.ts:17` | Reads `../../package.json` | Runtime version source | Yes |
| `mcp/src/server.ts:157` | `VERSION` | MCP handshake version | Yes |
| `mcp/test/server.test.ts:33` | Asserts handshake equals `package.json` | Test | Yes |
| `plugin/.mcp.json:5` | `cheapshot-mcp@0.1.4` | Plugin's MCP pin | Yes |
| `README.md:20` | `cheapshot-mcp@0.1.4` | Feature list names the plugin's pin | Yes |
| `README.md:26` | `cheapshot-mcp@0.1.4` | T3 Code note, standalone server command | Yes |
| `README.md:89` | `cheapshot-mcp@0.1.4` | Install snippet | Yes |
| `mcp/README.md:16` | `cheapshot-mcp@0.1.4` | Install snippet | Yes |
| `mcp/README.md:52` | `cheapshot-mcp@0.1.4` | Host config example | Yes |
| `site/src/content/docs/mcp.md:24` | `cheapshot-mcp@0.1.4` | Install snippet | Yes |
| `site/src/content/docs/mcp.md:35` | `cheapshot-mcp@0.1.4` | Cursor and Claude Desktop config | Yes |
| `site/src/content/docs/mcp.md:46` | `cheapshot-mcp@0.1.4` | Claude Code command | Yes |
| `site/src/content/docs/mcp.md:52` | `cheapshot-mcp@0.1.4` | Cline command | Yes |
| `site/src/content/docs/mcp.md:62` | `cheapshot-mcp@0.1.4` | OpenCode config | Yes |
| `site/src/content/docs/mcp.md:77` | `cheapshot-mcp@0.1.4` | pi config | Yes |
| `site/src/content/docs/mcp.md:89` | `cheapshot-mcp@0.1.4` | Other host config | Yes |
| `site/src/content/docs/mcp.md:99` | `cheapshot-mcp@0.1.4` | pi command | Yes |
| `scripts/check-plugin.sh:56` | Exact semver pin required | CI check | Yes |
| `scripts/check-plugin.sh:60` | Reads `mcp/package.json` version | CI check | Yes |
| `scripts/check-plugin.sh:62` | Pin must equal package version | CI check | Yes |
| `.github/workflows/npm-publish.yml:38` | Tag must equal `package.json` version | Publish gate | Yes |
| `docs/release.md:35` | Describes the pin equality check | Runbook | Yes |
| `docs/release.md:37` | Lists the files a bump moves together | Runbook | Yes |
| `docs/release.md:38` | Says the tag must match `mcp/package.json` | Runbook | Yes |
| `CHANGELOG.md:151` | `cheapshot-mcp stays at 0.1.4` | 0.6.6 release note | Yes |
| `CHANGELOG.md:249` | `cheapshot-mcp 0.1.3` | 0.6.0 release note | Historical |
| `site/src/content/docs/mcp.md:152` | `cheapshot-mcp 0.1.3 or later` | Feature history | Historical |
| `site/src/content/docs/mcp.md:153` | `cheapshot-mcp 0.1.4` | Feature history | Historical |

### Plugin

| File:line | Value | Role | Agrees with current release |
|---|---|---|---|
| `plugin/.claude-plugin/plugin.json:4` | `0.1.5` | Authoritative plugin version | Yes |
| `.claude-plugin/marketplace.json:12` | `0.1.5` | Marketplace entry | Yes |
| `scripts/check-plugin.sh:14` | Semver format check | CI check | Yes |
| `scripts/check-plugin.sh:17` | Marketplace must equal plugin manifest | CI check | Yes |
| `CHANGELOG.md:151` | `Ships with plugin 0.1.5` | 0.6.6 release note | Yes |
| `CHANGELOG.md:168` | `plugin 0.1.5` | Hook session-id note | Yes |
| `CHANGELOG.md:170` | `### Claude Code hook (plugin 0.1.5)` | 0.6.6 section heading | Yes |
| `CHANGELOG.md:249` | `plugin 0.1.1` | 0.6.0 release note | Historical |
| `docs/release.md:25` | `plugin 0.1.4` | 0.6.5 release record | Historical |
| `docs/release-phase3.md:7` | `0.1.0` | Precondition says both manifests are at 0.1.0 | No, stale |
| `docs/release-phase3.md:48` | Cache path `.../cheapshot/0.1.0/...` | Status-line copy example | No, stale example |
| `docs/release-phase3.md:57` | Says neither version is tied to the binary | Runbook | Yes |
| `site/src/content/docs/claude-code.md:75` | `plugin 0.1.3` | Mask hint history | Historical |
| `site/src/content/docs/claude-code.md:205` | `plugin 0.1.4` | `--all-rules` history | Historical |
| `site/src/content/docs/claude-code.md:209` | `plugin 0.1.4 pins cheapshot-mcp 0.1.4` | Pin history | Historical |
| `site/src/content/docs/claude-code.md:271` | Cache path `.../cheapshot/0.1.0/...` | Status-line copy example | No, stale example |
| `site/src/content/docs/redaction.md:194` | `plugin 0.1.4` | `--all-rules` history | Historical |
| `site/src/content/docs/redaction.md:199` | `plugin 0.1.4 pins 0.1.4` | Pin history | Historical |

The CLI table lists every declaration and mirror. Its feature-gate and history rows ("since 0.6.5", "0.6.1 or later") are a sample, not every such line: more sit at `plugin/skills/cheapshot/SKILL.md:60`, `plugin/skills/cheapshot/SKILL.md:69`, `plugin/skills/cheapshot/SKILL.md:150`, `site/src/content/docs/claude-code.md:80`, `site/src/content/docs/claude-code.md:86`, `site/src/content/docs/use.md:17`, `site/src/content/docs/redaction.md:116`, `mcp/src/args.ts:46` and `mcp/src/run.ts:96`, and in the dated plans under `docs/superpowers/`. None of them declares a current version.

### Out of scope

| File:line | Value | Why it is not one of the three versions |
|---|---|---|
| `Package.swift:1` | `swift-tools-version:5.9` | SwiftPM manifest format, not a package version |
| `site/package.json:4` | `0.0.1` | The docs site package version |
| `packaging/homebrew/cheapshot.rb:5` | `000...000` | SHA-256 placeholder, not a version |

## Disagreements

1. **The Phase 3 precondition is stale.** `docs/release-phase3.md:7` says `plugin/.claude-plugin/plugin.json` and `mcp/package.json` are both at `0.1.0`. The current values are `0.1.5` (`plugin/.claude-plugin/plugin.json:4`) and `0.1.4` (`mcp/package.json:3`). The line sits under "Preconditions (AGENT, done in Phase 3)" (`docs/release-phase3.md:5`), so it records the Phase 3 starting point; it is not a live gate, but it is false against the tree if read as current.

2. **Step 9.1 names the wrong constant and a stale number.** `docs/release.md:112` says to set `cheapshotVersion` to `0.5.0` and that "the version string is `0.5.0-dev` until this step by spec." The settable constant is `cheapshotBaseVersion` (`Sources/CheapshotCore/Version.swift:8`), `cheapshotVersion` is derived (`Sources/CheapshotCore/Version.swift:9`), the source tree reports `0.6.6` (`Tests/CheapshotCoreTests/VersionTests.swift:9`), and the source carries no `-dev` suffix (`Sources/CheapshotCore/Version.swift:8`). Step 9 sits in the v0.5.0 steps that the file keeps "as written" (`docs/release.md:7`), so it was right in its day; the live gap is that the binary release order (`docs/release.md:27`) does not name the version bump.

3. **Two cache-path examples still show plugin `0.1.0`.** `docs/release-phase3.md:48` and `site/src/content/docs/claude-code.md:271` both use `~/.claude/plugins/cache/all-caps-dev/cheapshot/0.1.0/...`. The current plugin is `0.1.5` (`plugin/.claude-plugin/plugin.json:4`). Both lines sit next to a note that the version segment changes with each release (`docs/release-phase3.md:47`, `site/src/content/docs/claude-code.md:272`), so they are examples rather than declarations, but they are out of date.

4. **Not a disagreement: the runbook's plugin 0.1.4 line is labelled history.** `docs/release.md:25` says "cheapshot-mcp 0.1.4 and plugin 0.1.4 went out after the binary." It sits inside the "v0.6.5 shipped 2026-11-29" section (`docs/release.md:19`; the next heading is `docs/release.md:27`), so it is already a dated release record. The current plugin `0.1.5` (`plugin/.claude-plugin/plugin.json:4`) shipped with 0.6.6 (`CHANGELOG.md:151`). Kept here only so the next inventory does not raise it again.

5. **Low: the site's plugin statements stop at 0.1.4.** `site/src/content/docs/claude-code.md:205` ("Since 0.6.5 (plugin 0.1.4)") and `site/src/content/docs/redaction.md:194` date `--all-rules` to plugin `0.1.4`, and `site/src/content/docs/claude-code.md:209` and `site/src/content/docs/redaction.md:199` say plugin `0.1.4` pins `cheapshot-mcp 0.1.4`. Each statement is accurate history, and the current plugin `0.1.5` (`plugin/.claude-plugin/plugin.json:4`) still pins `0.1.4` (`plugin/.mcp.json:5`), so nothing is false; the site just never names 0.1.5. A wording choice, not a version disagreement.

6. **The release runbook's status line is older than the file's own records.** `docs/release.md:5` says "Status: v0.5.0 shipped", while the same file records v0.6.0 (`docs/release.md:14`) and v0.6.5 (`docs/release.md:19`), and the binary is `0.6.6` (`Sources/CheapshotCore/Version.swift:8`). The file says it is a record "as written" (`docs/release.md:7`), so this is a historical status, not a live claim.

7. **No check ties the binary version to the tag.** `.github/workflows/release.yml:41` builds with `make build check`, and the `check` target (`Makefile:33`) only checks the binary is universal, has a macOS 13 floor, and carries a build stamp; it never compares the version to `github.ref_name`. The tap job's version check (`.github/workflows/release.yml:144` to `.github/workflows/release.yml:163`) only refuses a tag below the tap's current formula; it never reads `Sources/CheapshotCore/Version.swift`. `docs/release.md:29` says nothing checks the CHANGELOG date against the tag, and `docs/analysis/docs-check-release-runbook.md:10` records that `release.yml:41` builds whatever `Sources/CheapshotCore/Version.swift:8` holds. This is a missing check, not a disagreement between two declarations.

8. **No check ties the newest CHANGELOG heading to the binary version.** `CHANGELOG.md:147` reads `## 0.6.6 (2026-11-30)` and `Sources/CheapshotCore/Version.swift:8` reads `0.6.6`, so they agree now. No script or test compares them; `docs/analysis/docs-check-release-runbook.md:53` proposes the check. A later bump to one without the other would stay green.

9. **The fake binaries deliberately differ from the CLI.** `mcp/test/fake-bin/cheapshot:17` and `plugin/tests/fake-bin/cheapshot:17` default `FAKE_VERSION` to `0.6.1`, and `mcp/test/server.test.ts:54` asserts that value. The CLI is `0.6.6` (`Sources/CheapshotCore/Version.swift:8`). This is a fixture choice, and the tests also use `0.6.4`, `0.6.5` and `0.7.0` payloads (`mcp/test/run.test.ts:165`, `mcp/test/server.test.ts:365`, `mcp/test/run.test.ts:146`), so it is not a product mismatch.

10. **No check ties the doc install snippets to the MCP package version.** `scripts/check-plugin.sh:60` and `scripts/check-plugin.sh:62` compare only `plugin/.mcp.json:5` with `mcp/package.json:3`. The thirteen `cheapshot-mcp@0.1.4` snippets in `README.md:20`, `README.md:26`, `README.md:89`, `mcp/README.md:16`, `mcp/README.md:52` and `site/src/content/docs/mcp.md:24` to `site/src/content/docs/mcp.md:99` agree today only because the runbook says to move them in the same PR (`docs/release.md:37`). A bump that misses one stays green.

## Follow-ups

1. **Make `docs/release-phase3.md:7` version-agnostic or current.** Replace "both at `0.1.0`" with a pointer to `plugin/.claude-plugin/plugin.json:4` and `mcp/package.json:3`, or state the current values. The same file's line 57 already says the two are independent of the binary.

2. **Fix `docs/release.md:112`.** Name `cheapshotBaseVersion` (`Sources/CheapshotCore/Version.swift:8`) and `testVersionConstant` (`Tests/CheapshotCoreTests/VersionTests.swift:8`), drop the `0.5.0` and `0.5.0-dev` wording, and note that `cheapshotVersion` is derived (`Sources/CheapshotCore/Version.swift:9`). This is the same point as `docs/analysis/docs-check-release-runbook.md:20`.

3. **Refresh the cache-path examples.** Change `docs/release-phase3.md:48` and `site/src/content/docs/claude-code.md:271` to the current plugin version, or lead with the `claude plugin list --json` command at `docs/release-phase3.md:46` and `site/src/content/docs/claude-code.md:267` and keep the literal path as a fallback.

4. **Optional: name the current plugin on the site.** If wanted, add "or later" to `site/src/content/docs/claude-code.md:205` and `site/src/content/docs/redaction.md:194`, and let the pin sentences at `site/src/content/docs/claude-code.md:209` and `site/src/content/docs/redaction.md:199` cover 0.1.5. Nothing there is false today.

5. **No change for `docs/release.md:25`.** It is already under the v0.6.5 heading (`docs/release.md:19`); see Disagreements item 4.

6. **Add a tag-to-version gate.** Compare `./cheapshot --version` with `github.ref_name` in `release.yml` after `make build check` (`release.yml:41`), or add a script that reads `Sources/CheapshotCore/Version.swift:8` and the tag. This closes the gap recorded at `docs/release.md:29` and `docs/analysis/docs-check-release-runbook.md:10`.

7. **Add a CHANGELOG-to-version gate.** A script that reads the newest versioned heading in `CHANGELOG.md` (`CHANGELOG.md:147`) and compares it with `Sources/CheapshotCore/Version.swift:8`, skipping `## Unreleased` (`CHANGELOG.md:5`), would catch a one-sided bump. This is the check proposed at `docs/analysis/docs-check-release-runbook.md:53`.

8. **Keep the existing equality checks.** `scripts/check-plugin.sh:17` already ties `.claude-plugin/marketplace.json:12` to `plugin/.claude-plugin/plugin.json:4`, and `scripts/check-plugin.sh:60` and `scripts/check-plugin.sh:62` already tie `plugin/.mcp.json:5` to `mcp/package.json:3`. `npm-publish.yml:38` ties the MCP tag to the package version. No change is needed there.

9. **Gate the doc snippets.** Extend `scripts/check-plugin.sh` (after `scripts/check-plugin.sh:62`) to fail when any `cheapshot-mcp@X.Y.Z` in `README.md`, `mcp/README.md` or `site/src/content/docs/mcp.md` differs from `mcp/package.json:3`. That turns the hand step at `docs/release.md:37` into a check.
