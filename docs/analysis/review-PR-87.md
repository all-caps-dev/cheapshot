# Advisory review: PR #87, withheld line pins for a page-marker rule and a REDACTED rule (CHE-198)

Reviewed commit: `febfeab8fa8168535e212f206fa8471fc425f673`, the squash of PR #87, "tests: pin --json line withholding for a page-marker rule and a rule named REDACTED (CHE-198)". It adds `Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift` (219 lines) and `docs/analysis/withhold-page-marker-pins.md` (47 lines). No file under `Sources` changes. **Pinned tree: `2f0e9d37542a54387ac388ab51f4edeed5d79061` (`2f0e9d3`, main on 2026-12-03 before CHE-142).** Every file:line citation and every claim about behaviour below is about that commit; check them with `git show 2f0e9d3:<path>`. The test file and `Pipeline.swift` lines 1 to 185 are the same at `febfeab` and `2f0e9d3`; `Runner.swift` and `RunnerTests.swift` had moved by `2f0e9d3`, and their numbers are the `2f0e9d3` ones. Main has moved on since, so these line numbers do not match later trees.

This review is advisory. It ships nothing and does not stand in for `pre-push-review`. It is a static read: no build or test was run for it. The companion doc records the PR's own green run, 6 tests executed, 1 skipped, 0 failures (`docs/analysis/withhold-page-marker-pins.md:41`).

Status on later main: CHE-142 (`8ff6fa64`, PR #149, merged after `2f0e9d3`) landed item 4. `Pipeline.redactPages` now takes each line from the redacted `text` at its slot and no longer rebuilds and compares the text, the two marker-rule tests are renamed `...KeepsBodyLines` and assert the body lines, the newline control is renamed `testMarkerRuleThatEatsTheNewlineWithholdsItsPage` and keeps page 2, and the gap pin runs with its `CHEAPSHOT_PIN_GAPS` guard removed (`docs/analysis/withhold-page-marker-pins.md`, "Item 4 landed"). On that tree, correctness risks 2, 3 and 5, test gap 2 and follow-ups 2 and 3 no longer apply; risks 1 and 4, test gaps 1, 3, 4 and 5 and follow-ups 1 and 4 were not re-checked against it.

## Summary

PR #87 pins two `--json` line shapes that had no test: a custom rule that matches a `--- page N ---` marker, and a custom rule named REDACTED whose replacement is the same string `Pipeline.withheldLineText` uses for a withheld line.

On the review's focus question, would the pins fail if `--json` showed a line that the document text hides: yes for the Pipeline result that the JSON is built from, but the pins stop before the JSON envelope. `Runner.pdfEntry` emits `read.document.pages[].lines` through `lineJSON(alreadyRedacted:)` (`Sources/CheapshotCLI/Runner.swift:687`, `:156`), and `read.document` is the `redactPages` output from `Pipeline.readPDF` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:499`). The pins call `redactPages` directly with the same redacted `text` the reader builds (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:91`, `:203`), so a kept line that differed from the redacted text would fail the exact-array assertions at `RedactLinesPageMarkerPinTests.swift:95`, `:115`, `:134`, `:163` and `:182`, and the token and hex absence checks at `:97`, `:117`, `:162` and `:184`. What the pins do not do is read the serialized JSON: `lineJSON(alreadyRedacted:)` trusts its caller (`Runner.swift:156`), and no test in this commit goes through `pdfEntry`. The existing CLI test `testPDFJSONHasSourceShaAndPageLanes` (`Tests/CheapshotCLITests/RunnerTests.swift:468`) does assert one redacted PDF line (`RunnerTests.swift:499`), but for a body-text rule, not either shape here.

At `2f0e9d3` the pins are accurate about the behaviour of that tree. The marker rule withholds every line of every page on two- and three-page fixtures, the newline-eating control withholds every line, the body-eating rule keeps no line that the text hides, and the REDACTED rule keeps its lines. The opt-in gap pin asserts the item 4 fix and is skipped by default, as its comment says (`RedactLinesPageMarkerPinTests.swift:190-194`).

## Correctness risks

1. **The JSON seam is unpinned for these shapes.** The pins prove `Pipeline.redactPages` and stop there. The `--json` path is `Runner.pdfEntry` (`Sources/CheapshotCLI/Runner.swift:682`) emitting `read.document.pages[].lines` through `lineJSON(alreadyRedacted:)` (`Runner.swift:687`, `:156`), and nothing in this commit exercises it. A refactor that emitted `PDFSource.pages(of:)` lines directly, or that handed `lineJSON` raw lines, would leave every pin here green. The generic CLI test (`Tests/CheapshotCLITests/RunnerTests.swift:499`) covers the wiring for a body rule, so the exposure is narrow, but the two shapes in this PR are pinned only at the Pipeline layer.

2. **The rebuild assertion in the REDACTED pin restates the implementation's own check (minor).** `XCTAssertEqual(PDFSource.text(of: out), text.text)` (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:183`) is the same equality `Pipeline.redactPages` uses to decide to keep the lines (`Sources/CheapshotCore/Pipeline/Pipeline.swift:150`), so with today's code it passes whenever `:182` passes and adds no information. It is not tautological: a refactor that kept per-page lines without the rebuild check (the regression the test header warns about at `RedactLinesPageMarkerPinTests.swift:144-149`) would fail it. The proof of the kept array is the exact-value assertion at `:182`, and the leak proof is the hex-absence assertion at `:184`.

3. **The item 4 gap pin cannot run in CI.** It is guarded by `XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_PIN_GAPS"] == "1")` (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:193`), and CI runs `swift test --skip 'CheapshotCoreTests\.(OCRBandingTests|MaskDifferentialTests)/'` with no such variable (`ci.yml:58`). So the one pin that fails when item 4 is unfixed is invisible in CI. If item 4 lands and the guard is not removed, CI stays green while the pin's expectations rot.

4. **The body-eating pin leaves page 2 unasserted.** It asserts the token appears in no kept line and that page 1 is fully withheld (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:162-164`), but it records nothing about page 2's line texts (only its geometry, at `:165`), which is withheld today. Page 2 holds no token, so this is not a leak, but a future change to page 2's handling would go unpinned by this test.

5. **The marker pins encode today's availability loss, not the invariant alone.** `testTwoPageDocumentWithMarkerRuleWithholdsEveryLine` and `testThreePageDocumentWithMarkerRuleWithholdsEveryLine` assert every line is `[REDACTED]` (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:95`, `:115`). That is correct for today, and the companion doc says the arrays become a deliberate test change when item 4 lands (`docs/analysis/withhold-page-marker-pins.md:45`). The risk is procedural: the tests will fail on the item 4 branch before anyone updates them, which is intended, but it means the fix cannot land without editing these pins.

## Test gaps

1. **No CLI-level `--json` test for a page-marker rule or a REDACTED rule.** The pins call `Pipeline.redactPages` directly (for example `Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:91`, `:177`), and the JSON emitter at `Sources/CheapshotCLI/Runner.swift:687` is only covered by a body-rule fixture (`Tests/CheapshotCLITests/RunnerTests.swift:499`). A test that runs the CLI with `--json` on a marker-rule fixture and asserts `results[].pages[].lines[].text` would close the seam.

2. **The gap pin never runs in CI.** `Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:193` skips it unless `CHEAPSHOT_PIN_GAPS=1`, and `ci.yml:58` does not set it. The only test that asserts the item 4 behaviour is opt-in.

3. **Page 2 of the body-eating fixture is unasserted.** `testMarkerRuleThatEatsABodyLineNeverKeepsThatLine` (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:150`) checks the token and page 1, but not page 2's line texts.

4. **The REDACTED pin cannot tell a fully redacted page from a withheld one.** The pin says so itself (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:179-181`) and the doc repeats it (`docs/analysis/withhold-page-marker-pins.md:14`). That is a known limit of the line array, not a fixable gap in this test, but no assertion checks the page-level distinction by another signal such as the rebuild equality on a page with one plain line.

5. **No test compares the JSON `text` field with the JSON `lines` for these shapes.** `Runner.pdfEntry` emits both (`Sources/CheapshotCLI/Runner.swift:682-687`), so a test that rebuilt the text from the emitted lines would catch a divergence between the two fields. The Pipeline pins assert that rebuild (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:183`), but only before serialization.

## Follow-ups

1. Add one CLI test for the marker-rule shape that runs `--json` and asserts the emitted `lines[].text` are `[REDACTED]` and the emitted `text` hides `--- page 1 ---` and the address. Cite `Tests/CheapshotCLITests/RunnerTests.swift:468` for the existing pattern.

2. When item 4 lands, remove the skip guard at `Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:193`, update the two all-lines assertions at `:95` and `:115`, and keep the page-1 assertions at `:134` and `:163` as they are. Consider `XCTExpectFailure` instead of `XCTSkipUnless` so the pin runs in CI and flips when the fix lands.

3. (Superseded on later main, see the status note at the top: CHE-142 removed the rebuild check that the companion doc's "How each result happens" section describes, so shifting its numbers would not make it right.) At `2f0e9d3`, fix the companion doc's line numbers: `docs/analysis/withhold-page-marker-pins.md:21` cites `Pipeline.swift:148`, `:149`, `:150` and `:155`, which are `:149`, `:150`, `:151` and `:156` at `2f0e9d3`; `:23` cites `Pipeline.swift:100` for `withheldLineText`, which is `:101`. The doc names tree `2b15cbe` (`withhold-page-marker-pins.md:4`), where those numbers are right, but a reader on `2f0e9d3` lands one line early.

4. Consider asserting page 2 in `testMarkerRuleThatEatsABodyLineNeverKeepsThatLine` (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:150`) so its withheld state today is recorded.

## Verdict

sound with follow-ups

The pins are accurate, fail if the Pipeline result shows a line the redacted text hides, and add real coverage for two shapes that had none. The gaps are at the JSON seam (`Sources/CheapshotCLI/Runner.swift:687`), in CI visibility for the opt-in pin (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:193`), and in page 2 of the body-eating pin (`:162-165`). No source change is needed to land PR #87 as it is.
