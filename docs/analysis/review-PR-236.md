# Review: PR #236, test-gap inventories and test maps (11 docs)

Advisory review of the merged docs PR #236 (merge commit `885e2f83`), run read-only on 2026-12-09 against
this branch's base, origin/main `2fa5326` (#256, #258, #259, #260 and #261 on top of `df614ee7`). No file but this one was changed. The merged
text was read with `git show 885e2f83:<path>`; the cited sources with `git show 2fa5326:<path>`.

TLDR: 28 citations checked across all 11 docs. 17 still hold at the exact line, 10 moved, 1 is
a stale count. The moved rows are line shifts after the docs landed: +7 in `Runner.swift`, +1
in `Output.swift`, +23 to +38 in `ci.yml` (growing job by job), +20 in `check-workflows.sh`, +52 in `Rule.swift` from #258; the stale count is the new
test files in `Tests/CheapshotCoreTests`. Six docs need a line-number refresh; five do not.

## Summary

- PR #236 added 11 read-only inventories and test maps to `docs/analysis` (1545 insertions, no
  source or test change). Each doc states its build base and says it re-checked against
  origin/main `e5a2ec19`.
- Since `e5a2ec19` the tree gained: a `CHEAPSHOT_IMAGE_TIER` warning block inside `CLI.run`
  (`Runner.swift`, +7 lines at `:34-40`), one usage-text line (`Output.swift`, +1 at `:53-54`),
  the CHE-730 Vision-lock steps (`ci.yml`, df614ee7), the matching `check-workflows.sh` checks,
  one new test-support file, `Tests/CheapshotCoreTests/VisionWarmUp.swift` (c5c7429f, #265; the
  same-named CLI file already existed and ddfbbda4 changed it), 52 new lines in `Rule.swift` after
  its line 197 (01c11e1, #258) and 13 new test files in `Tests/CheapshotCoreTests` (#259, #260).
- Spot-check method: take the doc's claim, open the cited file at the cited line in the current
  tree, record whether the same declaration or branch is still there, and if not, where it is now.
- Verdict counts: 17 still true, 10 moved, 1 wrong (a stale count). The moved and wrong rows sit in six docs:
  `cli-test-map.md`, `core-test-map.md`, `test-floors-inventory.md`, `test-gaps-cli-runner.md`,
  `test-gaps-portable-ocr.md` and `test-gaps-redaction-core.md`.
- Substance held everywhere it was checked: the three stale floors (27, 79, 22) still sit under
  their suites' current counts (37, 80, 23), the eight `cueRules` entries are all still there (52
  lines lower), and the PDF, Clipboard, Pipeline, Masker and OCR gap rows still name the right branches.

## What changed

The 11 docs, what each pins, and its spot-check verdict in one pass.

| Doc | What it pins | Rows checked | Verdict |
|---|---|---|---|
| `docs/analysis/cli-test-map.md` | test file to `Sources/CheapshotCLI` line map | 3 | 1 true, 2 moved |
| `docs/analysis/core-test-map.md` | test file to `Sources/CheapshotCore` line map, counts | 4 | 3 true, 1 wrong (count) |
| `docs/analysis/test-floors-inventory.md` | 37 floor files, gates, stale floors | 5 | 2 true, 3 moved |
| `docs/analysis/test-gaps-cli-runner.md` | `Runner.swift` / `Output.swift` branch coverage | 3 | 3 moved |
| `docs/analysis/test-gaps-clipboard-pipeline.md` | Clipboard and Pipeline gaps G1 to G13 | 2 | 2 true |
| `docs/analysis/test-gaps-image-io.md` | ImageLoader and ImageEncoder gaps | 1 | 1 true |
| `docs/analysis/test-gaps-masker.md` | Masker branch map and gaps | 1 | 1 true |
| `docs/analysis/test-gaps-ocr.md` | OCR, VisionGate, WarmUp gaps | 2 | 2 true |
| `docs/analysis/test-gaps-pdf.md` | PDFSource and PDFLayerBoxes gaps | 3 | 3 true |
| `docs/analysis/test-gaps-portable-ocr.md` | Bands, Layout, ReadCoverage gaps | 2 | 1 true, 1 moved |
| `docs/analysis/test-gaps-redaction-core.md` | Redactor, Rule, RuleFile, Validators gaps | 2 | 1 true, 1 moved |

## Citation spot checks

Each row: the doc, its claim, the citation as printed there, what the current tree
(this branch's base, `2fa5326`) shows, and the verdict.

| Doc | Claim | Cited (in the doc) | Now at branch base 2fa5326 | Verdict |
|---|---|---|---|---|
| cli-test-map.md | `chapterMidpoints` spans the parse and midpoint math | `Sources/CheapshotCLI/Options.swift:99-118` | `public static func chapterMidpoints` at `:99`, ends `:118` | still true |
| cli-test-map.md | `CLI.writePrivateFile` body | `Sources/CheapshotCLI/Runner.swift:429-438` | starts `:436` | moved (+7) |
| cli-test-map.md | follow-up 1: `CLI.ffmpegTranscriber` | `Sources/CheapshotCLI/Runner.swift:985-989` | starts `:992` | moved (+7) |
| core-test-map.md | Summary: 65 files under `Tests/CheapshotCoreTests`, 6 support | count at `e5a2ec19` | 79 files, 7 support, 823 test functions (`VisionWarmUp.swift` from #265, 13 test files from #259 and #260) | wrong (stale count) |
| core-test-map.md | `Masker.flag` | `Sources/CheapshotCore/Mask/Masker.swift:345` | `static func flag` at `:345` | still true |
| core-test-map.md | `OCR.userReadBudget` and the `CHEAPSHOT_READ_BUDGET` clamp | `Sources/CheapshotCore/OCR/OCR.swift:64` | `:64` | still true |
| core-test-map.md | `Redactor.redact`, the portable source behind `LeakRegressionTests` | `Sources/CheapshotPortable/Redaction/Redactor.swift:145` | `public func redact` at `:145` | still true |
| test-floors-inventory.md | `floors_list` validates one floor per file | `scripts/lib-test-floors.sh:10-28` | function spans `:10-28` | still true |
| test-floors-inventory.md | three stale floors: 27, 79, 22, under counts 37, 80, 23 | `scripts/test-floors/...` | floors hold 27 / 79 / 22; suites hold `func test` 37 / 80 / 23 | still true |
| test-floors-inventory.md | the `redaction` group gates windows-core | `ci.yml:216` | `scripts/check-redaction-tests.sh` at `:254` | moved (+38) |
| test-floors-inventory.md | test-slow jobs read the `slow` group | `ci.yml:114,126,140` | `run-slow-suite.sh` steps at `:142`, `:159`, `:178` | moved |
| test-floors-inventory.md | cookie floor parity asserted | `scripts/check-workflows.sh:305-307` | parity match at `:325-327` | moved (+20) |
| test-gaps-cli-runner.md | row 41: `preconditionFailure` for a command handled above | `Runner.swift:35` | `:42` | moved (+7) |
| test-gaps-cli-runner.md | Covered: `redactRefusal` table | `Output.swift:128-141` | `:129-142` | moved (+1) |
| test-gaps-cli-runner.md | row 47: the `.noText` sentence | `Output.swift:138` | `case .noText:` at `:139` | moved (+1) |
| test-gaps-clipboard-pipeline.md | G5: CHE-133 text path guard in `readImage` | `Sources/CheapshotCore/Pipeline/Pipeline.swift:381` | guard at `:381` | still true |
| test-gaps-clipboard-pipeline.md | G1, G2, G3, G4 arms | `Sources/CheapshotCore/Clipboard/Clipboard.swift:78,79,96,105` | image-type loop `:78`, `!data.isEmpty` `:79`, `filePathURL` `:96`, `setString` `:105` | still true |
| test-gaps-image-io.md | E1: non-finite quality takes the default | `Sources/CheapshotCore/Redact/ImageEncoder.swift:261` | `guard quality.isFinite else { return RedactDefaults.quality }` at `:261` | still true |
| test-gaps-masker.md | the second blank gate on main's page | `Sources/CheapshotCore/Mask/Masker.swift:1017` | the `mainStatus` disjunct at `:1017` | still true |
| test-gaps-ocr.md | G7, G8: `flatColorShare` context and buffer guards | `Sources/CheapshotCore/OCR/OCR.swift:404,409` | `:404` context guard, `:409` data guard | still true |
| test-gaps-ocr.md | G10: `guard mean > 0` in `cellStatistics` | `Sources/CheapshotCore/OCR/OCR.swift:560` | `:560` | still true |
| test-gaps-pdf.md | G1: zero-page refusal | `Sources/CheapshotCore/PDF/PDFSource.swift:94` | `guard count > 0` at `:94` | still true |
| test-gaps-pdf.md | G4: `pixelSize` nil inside `process` | `Sources/CheapshotCore/PDF/PDFSource.swift:144-145` | `:144-145` | still true |
| test-gaps-pdf.md | G20, G21: the `boxes` dpi and crop guard | `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:40` | `:40` | still true |
| test-gaps-portable-ocr.md | `Bands.height` is 512 | `Sources/CheapshotPortable/OCR/Bands.swift:18` | `:18` | still true |
| test-gaps-portable-ocr.md | the non-gating Windows step | `.github/workflows/ci.yml:230` | "Other portable tests ... not gating" step at `:266-268`, its run line at `:268` | moved (+38) |
| test-gaps-redaction-core.md | the two cue guards | `Sources/CheapshotPortable/Redaction/Redactor.swift:267-268` | overlap skip `:267`, `k > 0` guard `:268` | still true |
| test-gaps-redaction-core.md | eight SECRET rules carry `cueRules` | `Rule.swift:328,333,341,344,347,356,372,387` | all eight still carry it, now at `:380`, `:385`, `:393`, `:396`, `:399`, `:408`, `:424`, `:439` | moved (+52, #258) |

## Risks

- Line-number drift is the whole risk. Ten of the 28 checks moved and one count went stale within two days
  of the merge, and every one traces to a known insertion (+7 in `Runner.swift`, +1 in `Output.swift`,
  +23 to +38 in `ci.yml`, +20 in `check-workflows.sh`, +52 in `Rule.swift`, new test files). A reader who jumps straight
  to a cited line gets the right neighborhood but not the right statement.
- The docs pin their own review base (`e5a2ec19`) but not a forward rule, so nothing tells a later
  reader that `test-gaps-cli-runner.md` rows after `Runner.swift:33` are uniformly +7 and
  `Output.swift` rows after `:52` are +1.
- `core-test-map.md` counts (65 files, 783 test functions) are a snapshot; any added test file or
  function makes them stale without making any single row wrong. At the branch base it is already
  79 files, 7 support and 823 test functions (#265 added a support file, #259 and #260 added 13 test files).
- The floor claims are the durable part: 27, 79, 22 under 37, 80, 23 all reproduce exactly today,
  and the three-group, 37-file shape holds. The stale-floor follow-ups in that doc are still open
  and still correct.
- No substantive error was found beyond the stale count: the one wrong row is a snapshot count, and
  the still-true rows cover every doc in the PR.

## Follow-ups

Docs with a moved or stale citation, one refresh card each. The only wrong row is the `core-test-map.md` count.

1. `docs/analysis/cli-test-map.md`: `writePrivateFile` is now `Runner.swift:436-445`,
   `ffmpegTranscriber` now `:992-996`, `cleanshotDir` now `:1059`, and every other `Runner.swift`
   row from `:34` on is +7; the `Output.swift` rows are +1 after `:52` (`usage` still starts `:11`,
   so `:11-122` becomes `:11-123` and `:156-171` becomes `:157-172`).
2. `docs/analysis/core-test-map.md`: the Summary table is 79 files, 7 support files and 823 test
   functions at `2fa5326`, after `Tests/CheapshotCoreTests/VisionWarmUp.swift` (#265) and the 13
   test files #259 and #260 added.
3. `docs/analysis/test-floors-inventory.md`: `ci.yml` rows are now `:91` (portable gate log),
   `:142/:159/:178` (test-slow jobs), `:254` (redaction gate), `:262` (windows bare portable),
   `:310` (cookie floor 5); `check-workflows.sh` parity is `:325-327` and the floors self-test call
   (`:425`) is now `:445`. The `ios-core.yml` rows
   (`:57/:67/:77`) did not move.
4. `docs/analysis/test-gaps-cli-runner.md`: the `preconditionFailure` is now `Runner.swift:42`;
   every `Runner.swift` row from `:34` on is +7, every
   `Output.swift` row from `:53` on is +1; the Covered table and Gaps rows 40 to 51 need the shift.
5. `docs/analysis/test-gaps-portable-ocr.md`: the non-gating Windows step is `ci.yml:266-268` (both cites, lines 34 and 193 of the doc).
6. `docs/analysis/test-gaps-redaction-core.md`: every `Rule.swift` cite from `:198` to `:481` is +52 after
   #258, and +53 from old `:482` on, where #258 split old `:481` into two lines. The eight `cueRules` lines are now `:380` to `:439`.
7. No refresh needed: `test-gaps-clipboard-pipeline.md`, `test-gaps-image-io.md`,
   `test-gaps-masker.md`, `test-gaps-ocr.md`, `test-gaps-pdf.md`. All checked rows still match.
8. Cheap hardening for the next inventory: state the shift rule once ("lines are at the named
   base; later commits shift them"), or cite by symbol plus line, so a +7 insertion does not age a
   whole table.
