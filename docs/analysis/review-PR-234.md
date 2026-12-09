# Review: PR #234, code notes on the read path (18 docs)

Advisory review of the merged docs PR #234 (e21ffb8e), 2026-12-09. Read-only pass: 24 file:line citations from 6 of the 18 notes docs were re-checked against this branch's base, origin/main 2fa5326 (no cited file changed between df614ee7 and 2fa5326).

## Summary

Of 24 spot-checked citations, 16 still point at the exact cited lines, 7 moved and 1 is wrong. Code commits after the merge shifted later lines: 82cee516 (#241, token tiers) added lines to `Sources/CheapshotCLI/Runner.swift` (net +7) and `Sources/CheapshotCLI/Output.swift` (net +1) and rewrote `Sources/CheapshotPortable/Tokens.swift`; df614ee7 (CHE-730, vision lock) grew `.github/workflows/ci.yml` (43 added, 5 removed, so later jobs moved by up to +38) and `scripts/check-workflows.sh` (23 added, 3 removed, net +20 after the insertion point); ddfbbda4 (CHE-738) changed `Tests/CheapshotCLITests/VisionWarmUp.swift`. The one wrong claim is in notes-token-estimate.md: the `(w * h) / 750` image rule it describes was replaced by the 28 px patch rule in 82cee516. Notes built on untouched files (Bands, ReadCoverage, VisionGate, PDFSource, Warm, `scripts/ci-changes.sh`, `scripts/ci-test-gate.sh`) are still exact line for line. Four docs need a refresh: notes-ci-changes.md, notes-cli-output.md, notes-vision-warmup.md and notes-token-estimate.md.

## What changed

PR #234 added 18 docs under `docs/analysis/` (3,560 lines), each a code note on one subsystem:

| Doc | Subject |
| --- | --- |
| notes-bands-coverage.md | Banded OCR planning, merge rules, read coverage |
| notes-ci-changes.md | Docs-only classification and the aggregate test gate |
| notes-cli-output.md | Output.swift, CLIIO and every stdout and JSON shape |
| notes-clipboard.md | Clipboard read path |
| notes-golden-fixtures.md | Golden fixture pipeline and the join marker |
| notes-image-loader.md | Image loading |
| notes-layout-algorithm.md | Layout merge, non-finite tops |
| notes-ledger-format.md | Ledger file format |
| notes-mcp-run.md | MCP run tool |
| notes-ocr-checked.md | Checked OCR pass and retry |
| notes-pdf-source.md | PDF text layer, lanes, render |
| notes-pipeline.md | Pipeline orchestration |
| notes-release-history.md | Release notes walk |
| notes-runner-flow.md | CLI runner dispatch |
| notes-statusline.md | Status line hook |
| notes-token-estimate.md | Token counting |
| notes-video-pipeline.md | Video frames and segments |
| notes-vision-warmup.md | VisionGate, budgets, warm |

No source file changed in the PR; the review below only grades its citations.

## Citation spot checks

Judgment is against the branch base, origin/main 2fa5326. "Moved" means the claim is still true but the line number shifted.

| Doc | Claim | Cited file:line | Judgment |
| --- | --- | --- | --- |
| notes-bands-coverage.md | Band height constant is 512 | `Sources/CheapshotPortable/OCR/Bands.swift:18` | still true |
| notes-bands-coverage.md | maxBands refused before any Vision request | `Sources/CheapshotCore/OCR/OCR.swift:102-105` | still true |
| notes-bands-coverage.md | Probe box area share is 0.5 | `Sources/CheapshotPortable/OCR/ReadCoverage.swift:15` | still true |
| notes-bands-coverage.md | Mask refuses a thin read | `Sources/CheapshotCore/Mask/Masker.swift:1020-1022` | still true |
| notes-bands-coverage.md | testNoBandsAtOrUnderOneBandHeight pins the boundary | `Tests/CheapshotPortableTests/BandsTests.swift:19-24` | still true |
| notes-ci-changes.md | README, CHANGELOG and site docs md count as code | `scripts/ci-changes.sh:23` | still true |
| notes-ci-changes.md | Gate passes on success, skip only with code=false | `scripts/ci-test-gate.sh:10`, `:13-15` | still true |
| notes-ci-changes.md | test-core needs changes and carries the exact gate | `scripts/check-workflows.sh:62`, `:82-84` | still true |
| notes-ci-changes.md | Aggregate test job uses always(), cancel fails it | `ci.yml:164-171`, `:170-171` | moved: job is now 202-217, always() at 209 |
| notes-ci-changes.md | test-mask-e2e is always macos-latest | `ci.yml:151` | moved: runs-on is now 189 |
| notes-ci-changes.md | Ungated jobs windows-core and friends | `ci.yml:186`, `:248`, `:274`, `:300` | moved: now 224, 286, 312, 338 (all +38) |
| notes-ci-changes.md | test needs exact, gate step carries NEEDS env | `scripts/check-workflows.sh:229-242` | moved: now 249-262 (+20), NEEDS assert at 261 |
| notes-cli-output.md | Usage opens with the version line | `Sources/CheapshotCLI/Output.swift:13` | still true |
| notes-cli-output.md | --help prints usage, returns 0 | `Sources/CheapshotCLI/Runner.swift:17` | still true |
| notes-cli-output.md | Text mode writes the redacted text plus a newline | `Sources/CheapshotCLI/Runner.swift:631` | moved: now 638 (+7 from 82cee516) |
| notes-cli-output.md | REDACT and EXIT CODES section headers | `Sources/CheapshotCLI/Output.swift:93`, `:112` | moved: now 94, 113 (+1) |
| notes-vision-warmup.md | Product reads use VisionGate.shared | `Sources/CheapshotCore/OCR/VisionGate.swift:29` | still true |
| notes-vision-warmup.md | A user read gets a 25 s budget | `Sources/CheapshotCore/OCR/OCR.swift:48` | still true |
| notes-vision-warmup.md | warm refuses any argument with exit 2 | `Sources/CheapshotCLI/Warm.swift:16-19` | still true |
| notes-vision-warmup.md | ensure() waits for a free gate before and after its one attempt | `Tests/CheapshotCLITests/VisionWarmUp.swift:32-36` | moved: now 41-45 (+9, ddfbbda4); the wait now also gives up after a 120 s timeout while the gate stays stuck (`VisionWarmUp.swift:47-61`), which the note does not say |
| notes-pdf-source.md | PDFDocument(url:) opens the file | `Sources/CheapshotCore/PDF/PDFSource.swift:88` | still true |
| notes-pdf-source.md | Locked document refused | `Sources/CheapshotCore/PDF/PDFSource.swift:92` | still true |
| notes-pdf-source.md | Non-finite, empty or over-cap side refused | `Sources/CheapshotCore/PDF/PDFSource.swift:136-137`, `:247` | still true (247 is maxCropRenderSide) |
| notes-token-estimate.md | Image cost is `(w * h) / 750` after scaling the long edge to 1568 px | `Sources/CheapshotPortable/Tokens.swift:5-11` | wrong: 82cee516 replaced it with `ceil(w / 28) * ceil(h / 28)` under two tiers (2576 px / 4784 tokens default, 1568 / 1568 standard), `Tokens.swift:4-24`, `:42-57`; `text(_:)` is now at 88 |

Tally: 16 still true, 7 moved, 1 wrong, across 6 docs.

## Risks

- Line-number citations decay with the next commit to the cited file. Both post-merge code commits (82cee516, df614ee7) moved anchors inside the two notes that carry the densest citation lists. This is the pattern to expect: early lines (before an insertion point) stay, later lines shift by the inserted count.
- A stale number is cheap to miss in a later read because the claim beside it still looks right, so a refresh that re-checks only prose can leave wrong anchors in place.
- Test-file cites drift too: ddfbbda4 changed `Tests/CheapshotCLITests/VisionWarmUp.swift`, which notes-vision-warmup.md cites at 19-43 and 32-36, and c5c7429f (#265) added a new `Tests/CheapshotCoreTests/VisionWarmUp.swift` the note does not know. Its `VisionGateTests.swift` cites are unaffected (that file has not changed since the merge).
- Staleness is not the only risk: a rewrite under a note can make its claim wrong, not just its line number. notes-token-estimate.md now describes an image formula the code no longer uses, and notes-vision-warmup.md misses the CHE-738 give-up path.

## Follow-ups

Docs with wrong or moved citations (refresh these four, in this order):

1. notes-ci-changes.md: re-pin `ci.yml` (was 151, 164-171, 169-179, 170-171, 186, 248, 274, 300; now 189, 202-217, the windows-core group at 224, 286, 312, 338, and the slow-job gates at 129, 146, 165, 188) and `scripts/check-workflows.sh:229-242` (now 249-262). Cause: df614ee7.
2. notes-cli-output.md: re-pin `Sources/CheapshotCLI/Runner.swift` cites at and after old line 34 (+7: 631 to 638, 689, 699, 706-707, 742-754, 758-764 and the rest of the list) and `Output.swift:93`, `:112` (+1: now 94, 113). Cause: 82cee516.
3. notes-token-estimate.md: wrong, not only moved. Rewrite the image section for the 28 px patch rule and the two tiers (`CHEAPSHOT_IMAGE_TIER`), and re-pin every `Tokens.swift` and `TokensEdgeTests.swift` cite. Cause: 82cee516.
4. notes-vision-warmup.md: re-pin `Tests/CheapshotCLITests/VisionWarmUp.swift` (19-43 is now 26-62, 32-36 is now 41-45) and describe the 120 s give-up (CHE-738) and the new Core-side `VisionWarmUp.swift`. Cause: ddfbbda4 (CLI copy), c5c7429f (Core copy).

notes-bands-coverage.md and notes-pdf-source.md re-checked clean. A future refresh can add the 12 docs not sampled here (notes-clipboard, notes-golden-fixtures, notes-image-loader, notes-layout-algorithm, notes-ledger-format, notes-mcp-run, notes-ocr-checked, notes-pipeline, notes-release-history, notes-runner-flow, notes-statusline, notes-video-pipeline); notes-runner-flow.md is the likeliest to have moved, since it leans on `Runner.swift`.

