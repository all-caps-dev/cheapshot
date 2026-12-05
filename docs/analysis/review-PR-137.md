# Advisory review: PR #137, OutputNaming counter and naming-mode pins (CHE-161)

Advisory review of squash commit `3e67687988364d5c45918513cb5e8a0a9ac39e41`, "tests: pin OutputNaming.outputName counter and naming modes (CHE-161) (#137)", merged 2026-12-03. This is not a pre-push-review and it ships nothing. It reads the commit (`git diff 3e67687~1 3e67687`), the current tree at `e6b98f94`, `OutputNaming.swift`, `OutputNamingTests.swift`, the portable test gate (`scripts/check-redact-portable-tests.sh`, `scripts/lib-test-floors.sh`, `scripts/test-floors/redact-portable/`) and `ci.yml`. The builder ran `swift test --filter CheapshotPortableTests.OutputNameCounterTests`: 6 tests executed, 0 failures. No source or test file was changed. Line numbers are from the current tree; the new test file is identical at `3e67687` and the current tree, and `OutputNaming.outputName` (OutputNaming.swift:78-104) is unchanged by the later CHE-138 and CHE-274 commits, so its lines hold at both.

**Scope.** The new suite `Tests/CheapshotPortableTests/OutputNameCounterTests.swift` (127 lines, 6 tests) and whether it pins exact names for every naming mode and counter edge.

**TLDR:** The pins are accurate and pass. Every naming mode is pinned for the counter edges nil, 1, 0 and 2, and `.redactedSuffix` also pins 999 and negatives. `.originalName` and `.originalUnlessSameFolder` do not pin 999 or a negative counter, but the counter code does not read the naming mode, so those combinations are redundant. The follow-up that matters is registering the suite with the portable gate (a floor file in `scripts/test-floors/redact-portable/`), so it runs on Windows and a deletion fails the gate; the rest are low-value additions.

## Summary

The commit adds one file, `Tests/CheapshotPortableTests/OutputNameCounterTests.swift` (127 lines), and changes nothing else. It calls `OutputNaming.outputName` directly (OutputNameCounterTests.swift:16-17) and pins:
- `.redactedSuffix`: the base name, counter 2 and 999, and the counter floor 1/0/-1/-5 as nil (OutputNameCounterTests.swift:22-40).
- `.originalName`: the base name, counters 3 and 2, `sameFolder: true` ignored, and the floor 1/0 as nil (OutputNameCounterTests.swift:44-55).
- `.originalUnlessSameFolder`: both `sameFolder` arms, counter 2 in both, and the floor 1/0 in both (OutputNameCounterTests.swift:59-75).
- webp conversion under `.writePNG`, refusal under `.refuse`, and conversion under the other two modes (OutputNameCounterTests.swift:79-96).
- the last-dot split and jpeg/JPEG lowercasing (OutputNameCounterTests.swift:98-108).
- unusable extensions, `.pdf`, and the bad names `""`, `.`, `..` (OutputNameCounterTests.swift:112-126).

On the focus question: the pins are exact and accurate for every naming mode at the counter edges nil, 1, 0 and 2, and `.redactedSuffix` also pins 999 and the negative floor. `.originalName` and `.originalUnlessSameFolder` do not pin 999 or a negative counter (Test gap 2), but the source's counter guard (OutputNaming.swift:82) and counter append (OutputNaming.swift:102) do not read the naming switch (OutputNaming.swift:96-100), so those combinations cannot diverge without also breaking a pinned row. `sameFolder: true` under `.redactedSuffix` is not pinned in this suite (Test gap 1), though the existing suite pins one such row (OutputNamingTests.swift:751).

The builder's run passed: 6 executed, 0 failures. It duplicates part of `OutputNamingTests.testOutputNameIsPureText` (OutputNamingTests.swift:746-778), which is already gated by the floor script.

## Correctness risks

1. **The new suite is not registered with the portable gate (medium for a pinning PR).** `scripts/check-redact-portable-tests.sh:17` reads its suites from the floor files in `scripts/test-floors/redact-portable/`, and `:28` builds the default filter from them (`floors_filter`, `scripts/lib-test-floors.sh:31-33`), giving `CheapshotPortableTests.(BlankCheckTests|...|OutputNamingTests|...)`. That directory has no `OutputNameCounterTests` file, and `OutputNameCounterTests` does not contain `OutputNamingTests`, so the filter never selects it. On Windows, the floor script is the only run of the portable redact tests (`.github/workflows/ci.yml:180-182`), and the other portable filter (`.github/workflows/ci.yml:187`) does not name the suite either, so it never runs there. On macOS it does run, through the full `swift test --skip ...` (`.github/workflows/ci.yml:58`), but the floor script does not count it, so a renamed or deleted suite leaves the macOS gate green. Failure scenario: a later edit deletes `OutputNameCounterTests.swift`; macOS `swift test --skip` still exits 0 because the suite is gone, and the floor script reports only the suites it knows, so CI stays green and these pins disappear without a red run. The script's own header says the PR that adds a suite adds its floor file (`scripts/check-redact-portable-tests.sh:5-7`). (At PR #137's base the suites were a hardcoded filter and floor list in the script itself; the move to floor files came later and did not add this suite.)

2. **The pins duplicate an already gated suite (low).** `OutputNamingTests.testOutputNameIsPureText` (OutputNamingTests.swift:746-778) already pins `.redactedSuffix` nil and 2 (and 999 with `sameFolder: true`), the counter floor 1/0/-5, `.originalName` nil and 3, `.originalUnlessSameFolder` nil in both arms and 2 with `sameFolder: true`, webp conversion and refusal, the last-dot split, and two unusable names (`x.txt`, `noext`). The new file repeats those rows with more comments; what it adds is the per-mode counter floor, counter 2 in the `sameFolder: false` arm, webp under the other modes and with a counter, `.JPEG` lowercasing in the name, and the other unusable names (`x.`, `.png`, `doc.pdf`, `""`, `.`, `..`). A future behavior change now has two files to update; if only one is updated, the other turns red. That is the cost of a pinning PR, not a defect, but until Correctness risk 1 is closed the rows the new suite adds are not gated coverage.

3. **The 999 pin is not the planner's cap (nit).** `outputName` accepts any counter at or above 2 (OutputNaming.swift:82, 102); the 999 cap lives in `walk` (OutputNaming.swift:395) and `RedactDefaults.maxSuffix` (RedactDefaults.swift:26). `OutputNameCounterTests.swift:26` pins 999 as a high counter, not as the cap, so a change to `maxSuffix` would not turn it red. That is correct for a pure-text test, but the header comment "the suffix candidates (-2 to -999)" (OutputNameCounterTests.swift:2) can be read as pinning the cap.

4. **The expected names hardcode the marker (nit).** The rows spell "-redacted" directly (for example OutputNameCounterTests.swift:24) instead of `RedactDefaults.marker` (RedactDefaults.swift:24). If the marker changes, this suite and `OutputNamingTests` both break, which is the intended pin; `RedactDefaults.swift:2-3` says only `RedactDefaultsTests` moves with a Q pick, and the marker is a fixed constant, so the hardcoding is consistent.

## Test gaps

1. **`sameFolder: true` under `.redactedSuffix` is not pinned in this suite.** No row at OutputNameCounterTests.swift:22-40 passes `sameFolder: true` with `.redactedSuffix`. The source ignores `sameFolder` there (OutputNaming.swift:96-100), and the existing suite pins one such row (OutputNamingTests.swift:751), so a regression that drops the marker when `sameFolder` is true is caught elsewhere, not here. A base-name and counter-2 row would close it.

2. **999 and negative counters are not pinned for `.originalName` or `.originalUnlessSameFolder`.** The rows at OutputNameCounterTests.swift:44-75 stop at 3 and 2. The counter guard (OutputNaming.swift:82) and append (OutputNaming.swift:102) do not read the naming mode, so the value is low, but a per-mode table would be complete.

3. **The `output` field is pinned only for two cases.** `ImageFormat.Output` is checked for webp conversion under `.redactedSuffix` (OutputNameCounterTests.swift:84) and for jpeg (OutputNameCounterTests.swift:107); the other modes check only `name`. `output` is computed before the naming switch (OutputNaming.swift:92), so it is mode-independent and the gap is low.

4. **The suite does not run the planner path.** It calls `outputName` directly (OutputNameCounterTests.swift:16-17), so `prepare`, `target` and `walk` are untouched. That is the stated scope, and `OutputNamingTests` covers the planner; not a gap for this PR, but worth stating so the suite is not read as planner coverage.

## Follow-ups

1. **Register the suite with the portable gate.** Add a floor file `scripts/test-floors/redact-portable/OutputNameCounterTests` holding `6` (`scripts/lib-test-floors.sh:2-3`); the filter and the per-suite count pick it up with no script edit. This makes the pins run on Windows and makes a deletion or rename fail the gate. If the floor files are left alone, add the suite to the Windows "Other portable tests" filter (`.github/workflows/ci.yml:187`) so it at least builds and runs there. This closes Correctness risk 1.

2. **Add the `sameFolder: true` `.redactedSuffix` rows** (base name and counter 2) to OutputNameCounterTests.swift:22-40, so the marker is pinned against a `sameFolder` regression in this suite as well. This closes Test gap 1.

3. **Consider a CHANGELOG "Tests and CI" entry** (CHANGELOG.md:62-72). The PR adds a suite and changes no product code; the section already carries test-only entries. CHANGELOG.md is outside this task's file list, so it belongs to a follow-up change.

4. **Decide whether to fold the new suite into `OutputNamingTests` or keep it separate.** Keeping it separate is fine if it is gated; folding it would remove the duplication at the cost of the per-mode readability. This addresses Correctness risk 2.

## Verdict

sound with follow-ups

The pins are accurate: every naming mode has exact-name rows for the counter edges nil, 1, 0 and 2, the webp policy, the last-dot split and the unusable names, and all 6 tests passed in the builder's run. The source handles counters independently of the naming mode (OutputNaming.swift:82, 102), so the combinations not pinned are redundant. The follow-up that matters is registering the suite with the portable gate (a floor file in `scripts/test-floors/redact-portable/`), so it runs on Windows and a deletion fails the gate; the rest are low-value additions. Nothing here changes redaction or masking behavior, since the PR is tests-only.
