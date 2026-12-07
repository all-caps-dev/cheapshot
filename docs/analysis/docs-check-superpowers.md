# Docs check: docs/superpowers plans and spec against the current repo layout

Advisory and read-only. No doc was changed. Checked at commit f9e4fb7c (`main`), against `git ls-files`; rechecked against the current tree origin/main e5a2ec19 in the 2026-12-07 morning review (no file was deleted or renamed between the two, so every row holds).

Scope: the four files in `docs/superpowers/`:

- `docs/superpowers/specs/2026-09-12-two-products-one-engine-design.md`
- `docs/superpowers/plans/2026-09-12-phase-0-1-core-split-and-audit-fixes.md`
- `docs/superpowers/plans/2026-09-13-phase-2-release-and-docs.md`
- `docs/superpowers/plans/2026-09-13-phase-3-plugin-and-mcp.md`

Each path named in those files was compared with `git ls-files`. Citations give the doc file and line where the path is named.

Citation codes used in the prose: `spec` = docs/superpowers/specs/2026-09-12-two-products-one-engine-design.md; `plan1` = docs/superpowers/plans/2026-09-12-phase-0-1-core-split-and-audit-fixes.md; `plan2` = docs/superpowers/plans/2026-09-13-phase-2-release-and-docs.md; `plan3` = docs/superpowers/plans/2026-09-13-phase-3-plugin-and-mcp.md. The tables use the same short codes.

The "Now at" column names the current location; those destination paths are not doc-named, so they carry no doc citation. The same goes for current paths mentioned in Follow-ups, which are labeled as current paths.

## Summary

The top-level layout the docs describe still exists: `Package.swift` (spec:16), `Sources/CheapshotCore/` (spec:17), `Sources/cheapshot/` (spec:18), `Tests/CheapshotCoreTests/` (spec:19), `plugin/` (spec:20), `mcp/` (spec:21), `.github/workflows/` (spec:22), `docs/` (spec:23), and `site/` (plan2:22). The CLI, video, PDF, OCR, plugin, MCP, Homebrew and docs-site paths are all present.

The main drift is a module split the docs predate. The redaction engine, layout arithmetic, token estimators and ledger moved from `Sources/CheapshotCore/...` to `Sources/CheapshotPortable/...` (for example, `Sources/CheapshotCore/Redaction/Rule.swift` at plan1:407 is now `Sources/CheapshotPortable/Redaction/Rule.swift`). The matching tests moved from `Tests/CheapshotCoreTests/` to `Tests/CheapshotPortableTests/`. The golden suite moved with them and grew from 30 cases (plan1:61) to 70 (current `GoldenTests` asserts at least 70).

Counts:

| Result | Paths |
|---|---|
| Still present at the named path | 101 |
| Moved to a different path | 19 |
| Gone, with no replacement | 7 |

Also gone as planned: the single-file `cheapshot.swift` (plan1:224), `Sources/CheapshotCore/Core.swift` (plan1:2691), `Sources/cheapshot/main.swift` (plan1:1318) and `Tests/CheapshotCoreTests/SmokeTests.swift` (plan1:223). The site's `index.md` (plan2:415) is now `index.mdx`.

## Paths that still exist

| Path | Named at |
|---|---|
| `.claude-plugin/marketplace.json` | spec:68; plan3:54 |
| `.github/workflows/` | spec:22 |
| `.github/workflows/ci.yml` | plan2:36; plan3:82 |
| `.github/workflows/pages.yml` | plan2:38 |
| `.github/workflows/release.yml` | plan2:37 |
| `.gitignore` | plan1:225; plan2:46 |
| `LICENSE` | plan2:34; plan2:53 |
| `Makefile` | plan1:34; plan1:330 |
| `Package.swift` | spec:16; spec:259; plan1:33 |
| `README.md` | plan1:331; plan2:35 |
| `Sources/CheapshotCLI/CLIIO.swift` | plan1:53; plan1:1314 |
| `Sources/CheapshotCLI/Options.swift` | plan1:52; plan3:67 |
| `Sources/CheapshotCLI/Output.swift` | plan1:55; plan3:69 |
| `Sources/CheapshotCLI/Runner.swift` | plan1:54; plan3:68 |
| `Sources/CheapshotCore/` | spec:17; spec:259 |
| `Sources/CheapshotCore/OCR/ImageLoader.swift` | plan1:41 |
| `Sources/CheapshotCore/OCR/OCR.swift` | plan1:42 |
| `Sources/CheapshotCore/PDF/PDFSource.swift` | plan1:50; plan1:3092 |
| `Sources/CheapshotCore/Version.swift` | plan1:36; plan1:405 |
| `Sources/CheapshotCore/Video/FFmpegFrameSource.swift` | plan1:48 |
| `Sources/CheapshotCore/Video/FrameSource.swift` | plan1:47 |
| `Sources/CheapshotCore/Video/VideoTranscriber.swift` | plan1:49 |
| `Sources/cheapshot/` | spec:18; spec:259 |
| `Sources/cheapshot/Cheapshot.swift` | plan1:56; plan1:1317 |
| `Tests/CheapshotCLITests/OptionsTests.swift` | plan1:63; plan3:70 |
| `Tests/CheapshotCLITests/RunnerTests.swift` | plan1:63; plan3:514 |
| `Tests/CheapshotCoreTests/` | spec:19 |
| `Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift` | plan1:60 |
| `Tests/CheapshotCoreTests/PDFSourceTests.swift` | plan1:60 |
| `Tests/CheapshotCoreTests/VideoTranscriberTests.swift` | plan1:2694 |
| `docs/` | spec:23 |
| `docs/credits.md` | spec:232; plan2:44; plan3:81 |
| `docs/product-brief.md` | spec:3 |
| `docs/release-phase3.md` | plan3:83 |
| `docs/release.md` | plan2:45 |
| `docs/research/2026-09-12-pdf-pipeline-notes.md` | spec:192 |
| `docs/research/2026-09-12-structured-output.md` | spec:168 |
| `docs/research/2026-09-12-video-frames.md` | plan2:670 (glob) |
| `docs/site-colors.txt` | plan2:653 |
| `docs/superpowers/plans/2026-09-12-phase-0-1-core-split-and-audit-fixes.md` | plan1:3430 |
| `docs/superpowers/plans/2026-09-13-phase-2-release-and-docs.md` | plan2:800 |
| `docs/superpowers/plans/2026-09-13-phase-3-plugin-and-mcp.md` | plan3:1768 |
| `docs/superpowers/specs/2026-09-12-two-products-one-engine-design.md` | plan1:11; plan2:11; plan3:11 |
| `mcp/` | spec:21 |
| `mcp/.gitignore` | plan3:956 |
| `mcp/LICENSE` | plan3:1074 |
| `mcp/README.md` | plan3:71 |
| `mcp/package-lock.json` | plan3:1289 |
| `mcp/package.json` | plan3:71 |
| `mcp/src/args.ts` | plan3:73 |
| `mcp/src/index.ts` | plan3:75 |
| `mcp/src/run.ts` | plan3:72 |
| `mcp/src/server.ts` | plan3:74 |
| `mcp/test/args.test.ts` | plan3:76 |
| `mcp/test/fake-bin/cheapshot` | plan3:77 |
| `mcp/test/server.test.ts` | plan3:76 |
| `mcp/tsconfig.json` | plan3:71 |
| `packaging/homebrew/README.md` | plan2:337 |
| `packaging/homebrew/cheapshot.rb` | plan2:39 |
| `plugin/` | spec:20 |
| `plugin/.claude-plugin/plugin.json` | spec:63; plan3:55 |
| `plugin/.mcp.json` | spec:67; plan3:59 |
| `plugin/hooks/cheapshot-read.sh` | spec:65; plan3:57 |
| `plugin/hooks/hooks.json` | spec:64; plan3:56 |
| `plugin/scripts/cheapshot-statusline.sh` | plan3:60 |
| `plugin/skills/cheapshot/SKILL.md` | spec:66; plan3:58 |
| `plugin/tests/fake-bin/cheapshot` | plan3:61 |
| `plugin/tests/test-hook.sh` | plan3:62 |
| `plugin/tests/test-statusline.sh` | plan3:63 |
| `scripts/check-formula.sh` | plan2:338 |
| `scripts/check-license.sh` | plan2:63 |
| `scripts/check-mcp.sh` | plan3:65 |
| `scripts/check-phase2.sh` | plan2:799; plan3:1942 |
| `scripts/check-phase3.sh` | plan3:66 |
| `scripts/check-plugin.sh` | plan3:64 |
| `scripts/check-readme.sh` | plan2:741; plan3:715 |
| `scripts/check-site.sh` | plan2:417 |
| `scripts/check-workflows.sh` | plan2:137; plan3:1919 |
| `site/**` | plan2:22; plan2:38 |
| `site/.nvmrc` | plan2:40 |
| `site/astro.config.mjs` | plan2:40; plan3:79 |
| `site/package.json` | plan2:40 |
| `site/public/.nojekyll` | plan2:43 |
| `site/public/favicon.svg` | plan2:43 |
| `site/src/content.config.ts` | plan2:42 |
| `site/src/content/docs/` | spec:232 |
| `site/src/content/docs/*.md` | plan2:41 |
| `site/src/content/docs/claude-code.md` | plan3:78 |
| `site/src/content/docs/credits.md` | plan2:721; plan3:81 |
| `site/src/content/docs/install.md` | plan2:415 |
| `site/src/content/docs/ledger.md` | plan3:1894 |
| `site/src/content/docs/mcp.md` | plan3:78 |
| `site/src/content/docs/pdf.md` | plan2:41 |
| `site/src/content/docs/redaction.md` | plan2:619 |
| `site/src/content/docs/research/pdf-pipeline.md` | plan2:41; plan2:619 |
| `site/src/content/docs/research/structured-output.md` | plan2:41; plan2:619 |
| `site/src/content/docs/research/video-frames.md` | plan2:41; plan2:619 |
| `site/src/content/docs/use.md` | plan2:415; plan3:692 |
| `site/src/content/docs/video.md` | plan2:41 |
| `site/src/styles/custom.css` | plan2:717 |
| `site/tsconfig.json` | plan2:40 |

## Paths that moved or are gone

### Moved

| Path named in the docs | Named at | Now at |
|---|---|---|
| `Sources/CheapshotCore/Redaction/Validators.swift` | plan1:406 | `Sources/CheapshotPortable/Redaction/Validators.swift` |
| `Sources/CheapshotCore/Redaction/Rule.swift` | plan1:407; plan2:666 | `Sources/CheapshotPortable/Redaction/Rule.swift` |
| `Sources/CheapshotCore/Redaction/Redactor.swift` | plan1:408 | `Sources/CheapshotPortable/Redaction/Redactor.swift` |
| `Sources/CheapshotCore/Redaction/RuleFile.swift` | plan1:955 | `Sources/CheapshotPortable/Redaction/RuleFile.swift` |
| `Sources/CheapshotCore/OCR/Layout.swift` | plan1:2176 | `Sources/CheapshotPortable/OCR/Layout.swift` |
| `Sources/CheapshotCore/Tokens.swift` | plan1:2442 | `Sources/CheapshotPortable/Tokens.swift` |
| `Sources/CheapshotCore/Ledger/Ledger.swift` | plan1:1755; plan3:517 | `Sources/CheapshotPortable/Ledger/Ledger.swift` |
| `Sources/CheapshotCore/Ledger/LedgerMigration.swift` | plan1:1756 | `Sources/CheapshotPortable/Ledger/LedgerMigration.swift` |
| `Tests/CheapshotCoreTests/ValidatorsTests.swift` | plan1:412 | `Tests/CheapshotPortableTests/ValidatorsTests.swift` |
| `Tests/CheapshotCoreTests/RedactorTests.swift` | plan1:452 | `Tests/CheapshotPortableTests/RedactorTests.swift` |
| `Tests/CheapshotCoreTests/GoldenTests.swift` | plan1:675 | `Tests/CheapshotPortableTests/GoldenTests.swift` |
| `Tests/CheapshotCoreTests/RuleFileTests.swift` | plan1:956 | `Tests/CheapshotPortableTests/RuleFileTests.swift` |
| `Tests/CheapshotCoreTests/LayoutTests.swift` | plan1:2177 | `Tests/CheapshotPortableTests/LayoutTests.swift` |
| `Tests/CheapshotCoreTests/TokensTests.swift` | plan1:2445 | `Tests/CheapshotPortableTests/TokensTests.swift` |
| `Tests/CheapshotCoreTests/LedgerTests.swift` | plan1:1759 | `Tests/CheapshotPortableTests/LedgerTests.swift` |
| `Tests/CheapshotCoreTests/LedgerMigrationTests.swift` | plan1:1760 | `Tests/CheapshotPortableTests/LedgerMigrationTests.swift` |
| `Tests/CheapshotCoreTests/Golden/cases/NN-name.txt` | plan1:61; plan1:676; plan2:666 | `Tests/CheapshotPortableTests/Golden/cases/` |
| `Tests/CheapshotCoreTests/Golden/expected/NN-name.txt` | plan1:61; plan1:676 | `Tests/CheapshotPortableTests/Golden/expected/` |
| `site/src/content/docs/index.md` | plan2:415; plan2:546 | `site/src/content/docs/index.mdx` |

### Gone

| Path named in the docs | Named at | Note |
|---|---|---|
| `cheapshot.swift` | plan1:5; plan1:224 | Deleted by Phase 0 Task 1 as planned. |
| `Sources/CheapshotCore/Core.swift` | plan1:221; plan1:2691 | Deleted by Phase 1 Task 11 as planned. |
| `Sources/cheapshot/main.swift` | plan1:222; plan1:1318 | Deleted by Phase 1 Task 7 as planned. |
| `Tests/CheapshotCoreTests/SmokeTests.swift` | plan1:223; plan1:411 | Renamed to `RedactorTests.swift`, which later moved to `Tests/CheapshotPortableTests/`. |
| `docs/licensing-animated.svg` | spec:246; plan1:3471; plan2:55 | Deleted with the MIT relicense in Phase 2 Task 1. |
| `docs/licensing.png` | plan2:55 | Deleted with the MIT relicense in Phase 2 Task 1. |
| `docs/README.md` | plan2:122 | Deleted on purpose in Phase 2 (`7c17100a`, "only documented deleted images"); it was the licensing-assets note, not a general `docs/` index. |

## Follow-ups

1. Fix the redaction and golden-suite paths before reusing the plans. Any step that says to edit `Sources/CheapshotCore/Redaction/Rule.swift` (plan2:666) now means `Sources/CheapshotPortable/Redaction/Rule.swift`. The same applies to the golden cases directory (plan2:666) and to every file in the Moved table above.

2. The golden suite is no longer 30 cases. Phase 1 says "30 pairs" (plan1:61) and its sample `GoldenTests` asserts 30 (plan1:708). The current test asserts at least 70, and `git ls-files` shows 70 case files. A re-run of the old instruction would fail.

3. The docs-site glob in the plan misses the splash page: `site/src/content/docs/*.md` (plan2:41) does not match the current `index.mdx` (plan2:415 names the old `index.md`). The current site check already handles it: `scripts/check-site.sh:13` finds both `.md` and `.mdx`. Only a new check copied from the plan's glob would skip the home page.

4. `docs/README.md` (plan2:122) is absent, as intended: that step was a one-time cleanup grep that already allowed for the file being missing (`2>/dev/null`), and the file was deleted in `7c17100a` because it only described the deleted licensing images. No action.

5. The Phase 1 accessibility step still checks `docs/licensing-animated.svg` (plan1:3471), but Phase 2 deletes that file (plan2:55). The spec's rule about its `role`, `<title>` and reduced-motion branch (spec:246) is historical only. A re-run of Phase 1's step today would fail on a missing file.

6. The file-structure maps are incomplete as maps of today's tree. They predate the current `Sources/CheapshotPortable/` folder and the newer `Sources/CheapshotCore/` folders (`Mask/`, `Pipeline/`, `Clipboard/`, `Redact/`, `BuildInfo.swift`, `Exports.swift`), plus `ci/windows/`, `docs/analysis/`, `docs/measurements/`, `site/i18n.mjs`, `site/src/i18n/`, `site/scripts/i18n-status.mjs`, `plugin/hooks/cheapshot-warm.sh` and the extra workflows (`claude-review.yml`, `claude-second-review.yml`, `ios-core.yml`, `npm-publish.yml`). These are current paths, not doc-named. Use the docs for intent, not as a directory listing.

7. The directory names are easy to confuse. `Sources/CheapshotCore/Redaction/` no longer exists; the current `Sources/CheapshotCore/Redact/` does, and it holds a different set of files. The rule engine is under the current `Sources/CheapshotPortable/Redaction/`. A path check that treats `Redaction` and `Redact` as the same folder will give the wrong answer.

8. The spec's architecture block (spec:15-23) still matches the top-level layout, but its one-line description of `Sources/CheapshotCore/` (spec:17) is now split: OCR, video and PDF stay in Core; redaction rules, layout, tokens and the ledger are in Portable.

9. The release runbooks are present at the named paths: `docs/release.md` (plan2:45) and `docs/release-phase3.md` (plan3:83). This note checks only that the paths exist; their content has drifted from the workflows and the tree, which `docs/analysis/docs-check-release-docs.md` and `docs/analysis/docs-check-changelog-tags.md` cover. No path action.

10. The plugin, MCP and site paths all still exist at the named locations, including `plugin/.mcp.json` (spec:67), `mcp/src/server.ts` (plan3:74) and `site/src/content/docs/claude-code.md` (plan3:78). No action.
