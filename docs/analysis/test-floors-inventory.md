# scripts/test-floors inventory

Read-only inventory of `scripts/test-floors`, built at `f9e4fb7c` on 2026-12-06 and checked in
review against the current tree origin/main `e5a2ec19`, where #229 raised three redaction floors
(CookieChainTests 55 to 58, MarkupDecodeTests 59 to 79, RedactorTests 38 to 50). No floor
file, script or workflow changed. A floor is the fewest tests a suite may run, not the count it
runs (`scripts/lib-test-floors.sh:2-6`); adding tests without raising a floor still passes.

## Summary

- 37 floor files in three groups: 23 in `scripts/test-floors/redaction`, 11 in
  `scripts/test-floors/redact-portable`, and 3 in `scripts/test-floors/slow`. The numbers add to
  577.
- `scripts/lib-test-floors.sh` is the shared reader: `floors_list` (`:10-28`) validates one floor
  per file and prints "Suite floor", `floor_for` (`:33-38`) reads one slow floor by suite name,
  `floors_filter` (`:41-43`) builds the `swift test --filter` regex, `suite_count` (`:49-56`)
  counts a suite's executed tests less skipped tests, and `floors_short` (`:63-77`) compares each
  count to its floor and warns when a suite is over its floor.
- The `redaction` group gates windows-core through `scripts/check-redaction-tests.sh`
  (`ci.yml:216`). That script also runs locally on macOS (`scripts/check-redaction-tests.sh:5`).
  It also requires the named `GoldenTests.testGoldenCases` case to pass
  (`scripts/check-redaction-tests.sh:29,39`), which a per-suite count cannot see.
- The `redact-portable` group gates macOS test-core by reading the Tests step's log
  (`ci.yml:68`, `scripts/check-redact-portable-tests.sh:41-50`) and windows-core bare
  (`ci.yml:224`). It also requires the named three-gate test to pass
  (`scripts/check-redact-portable-tests.sh:64,76`). On macOS the over-floor warning is off because
  four suites run extra Apple-only tests (`scripts/check-redact-portable-tests.sh:34-40`; the
  script's comment there says three, but the Floors table below lists four). Windows drops
  CookieChainDifferentialTests from this gate (`scripts/check-redact-portable-tests.sh:38`); there
  windows-cookie-fuzz runs it through `scripts/run-slow-suite.sh` and passes its floor explicitly
  (`ci.yml:272`), and `check-workflows.sh:305-307` asserts that number matches
  `scripts/test-floors/redact-portable/CookieChainDifferentialTests`.
- The `slow` group is read by `scripts/run-slow-suite.sh:12-17` for the test-slow-* jobs
  (`ci.yml:114,126,140`) and by `scripts/check-ios-core.sh:50-53` for the ios-slow-* jobs
  (`ios-core.yml:57,67,77`).
- Three floors sit below the number of tests their suite runs on every gating platform (see
  below). No floor is above its suite's count, so no floor fails a gate; the three leave newer
  tests unguarded.
- The task named `scripts/check-test-floors`, which does not exist. The checker is
  `scripts/test-check-test-floors.sh`, called from `scripts/check-workflows.sh:425`.

TLDR: 37 one-number files, three gates, 577 pinned tests; three floors (LedgerTests,
MarkupDecodeTests, OutputNamingTests) are below their suite's count and could be raised.

## Floors

One row per floor file. `Suite` is the XCTest class the file pins. `Gate` is the CI path that
reads the file.

| Floor file and line | Suite | Floor | Gate and notes |
|---|---|---|---|
| `scripts/test-floors/redaction/CookieChainTests:1` | CookieChainTests | 58 | windows-core |
| `scripts/test-floors/redaction/GoldenRulesTests:1` | GoldenRulesTests | 11 | windows-core |
| `scripts/test-floors/redaction/GoldenTests:1` | GoldenTests | 4 | windows-core; plus the named `testGoldenCases` check |
| `scripts/test-floors/redaction/IPAddressTests:1` | IPAddressTests | 20 | windows-core |
| `scripts/test-floors/redaction/LedgerEdgeCaseTests:1` | LedgerEdgeCaseTests | 6 | windows-core |
| `scripts/test-floors/redaction/LedgerEntryCodingTests:1` | LedgerEntryCodingTests | 8 | windows-core |
| `scripts/test-floors/redaction/LedgerMigrationAtomicTests:1` | LedgerMigrationAtomicTests | 1 | windows-core; the PowerShell UTF-16 case (CHE-246) |
| `scripts/test-floors/redaction/LedgerMigrationOrderTests:1` | LedgerMigrationOrderTests | 3 | windows-core |
| `scripts/test-floors/redaction/LedgerMigrationResumeTests:1` | LedgerMigrationResumeTests | 12 | windows-core; 14 methods, 2 `XCTSkip` on Windows, so 12 is the Windows count |
| `scripts/test-floors/redaction/LedgerMigrationTests:1` | LedgerMigrationTests | 12 | windows-core |
| `scripts/test-floors/redaction/LedgerTests:1` | LedgerTests | 27 | windows-core; looks stale |
| `scripts/test-floors/redaction/MarkupDecodeDifferentialTests:1` | MarkupDecodeDifferentialTests | 3 | windows-core |
| `scripts/test-floors/redaction/MarkupDecodeTests:1` | MarkupDecodeTests | 79 | windows-core; looks stale (one under) |
| `scripts/test-floors/redaction/OCRConfusableTests:1` | OCRConfusableTests | 7 | windows-core |
| `scripts/test-floors/redaction/RedactorTests:1` | RedactorTests | 50 | windows-core |
| `scripts/test-floors/redaction/RuleCatalogTests:1` | RuleCatalogTests | 6 | windows-core |
| `scripts/test-floors/redaction/RuleFileErrorTextTests:1` | RuleFileErrorTextTests | 11 | windows-core |
| `scripts/test-floors/redaction/RuleFileTests:1` | RuleFileTests | 6 | windows-core |
| `scripts/test-floors/redaction/RuleFileV2Tests:1` | RuleFileV2Tests | 17 | windows-core |
| `scripts/test-floors/redaction/RuleNameTests:1` | RuleNameTests | 5 | windows-core |
| `scripts/test-floors/redaction/ValidatorsCallShapeTests:1` | ValidatorsCallShapeTests | 4 | windows-core |
| `scripts/test-floors/redaction/ValidatorsShapeHelperTests:1` | ValidatorsShapeHelperTests | 5 | windows-core |
| `scripts/test-floors/redaction/ValidatorsTests:1` | ValidatorsTests | 18 | windows-core |
| `scripts/test-floors/redact-portable/BlankCheckTests:1` | BlankCheckTests | 5 | test-core and windows-core |
| `scripts/test-floors/redact-portable/CookieChainDifferentialTests:4` | CookieChainDifferentialTests | 5 | test-core only: windows-core drops it from the portable gate (`scripts/check-redact-portable-tests.sh:38`); windows-cookie-fuzz passes 5 explicitly (`ci.yml:272`), parity asserted (`check-workflows.sh:305-307`) |
| `scripts/test-floors/redact-portable/FlatPDFCheckTests:2` | FlatPDFCheckTests | 38 | test-core and windows-core; 39 on macOS, `testPDFKitReadsTheTableSizes` is PDFKit-gated |
| `scripts/test-floors/redact-portable/FlatPDFWriterTests:2` | FlatPDFWriterTests | 24 | test-core and windows-core; 25 on macOS, `testPDFKitRoundTrip` is PDFKit-gated |
| `scripts/test-floors/redact-portable/ImageFormatTests:1` | ImageFormatTests | 1 | test-core and windows-core |
| `scripts/test-floors/redact-portable/JPEGScanVerifierTests:2` | JPEGScanVerifierTests | 22 | test-core and windows-core; 31 on macOS, 9 are ImageIO-gated |
| `scripts/test-floors/redact-portable/MetadataScrubJPEGTests:2` | MetadataScrubJPEGTests | 28 | test-core and windows-core; 29 on macOS, `testRealImageIOEncodesStripCleanly` is ImageIO-gated |
| `scripts/test-floors/redact-portable/MetadataScrubPNGTests:1` | MetadataScrubPNGTests | 19 | test-core and windows-core |
| `scripts/test-floors/redact-portable/OutputNamingTests:1` | OutputNamingTests | 22 | test-core and windows-core; looks stale |
| `scripts/test-floors/redact-portable/RedactDefaultsTests:1` | RedactDefaultsTests | 1 | test-core and windows-core |
| `scripts/test-floors/redact-portable/RedactOutcomeTests:1` | RedactOutcomeTests | 10 | test-core and windows-core; plus the named three-gate test check |
| `scripts/test-floors/slow/MaskDifferentialTests:2` | MaskDifferentialTests | 19 | test-slow-mask (`ci.yml:126`) and ios-slow-mask (`ios-core.yml:67`); 22 execute, 3 skip unless `CHEAPSHOT_LARGE_FUZZ=1` |
| `scripts/test-floors/slow/OCRBandingTests:1` | OCRBandingTests | 9 | test-slow-banding (`ci.yml:114`) and ios-slow-banding (`ios-core.yml:57`) |
| `scripts/test-floors/slow/RedactLargePageTests:2` | RedactLargePageTests | 1 | test-slow-redact (`ci.yml:140`) and ios-slow-redact (`ios-core.yml:77`); one test, its own runner since PR #185 |

## Floors that look stale

The count below is `func test` declarations in the suite's Swift file. XCTest runs one test per
method, but a method can `XCTSkip`, so confirm the executed count against a CI log before raising a
floor. None of these floors is above its suite's count, so none fails a gate. Each leaves newer
tests unguarded, and `floors_short` warns about a suite over its floor when the caller passes a
floor directory (`scripts/lib-test-floors.sh:69-71`). `check-redaction-tests.sh:30` passes the
directory, so the first two warn on windows-core. `check-redact-portable-tests.sh:36-40` passes
none on macOS, so OutputNamingTests does not warn there; it does on Windows.

| Floor file and line | Pinned | Current test methods | Why it looks stale |
|---|---|---|---|
| `scripts/test-floors/redaction/LedgerTests:1` | 27 | 37 (`Tests/CheapshotPortableTests/LedgerTests.swift`) | The floor was created in PR #182 (`923f4ae4`) from a pre-PR windows-latest run of 27, while that PR added 107 lines of location and long-path tests to the file. Ten test methods are above the floor. |
| `scripts/test-floors/redaction/MarkupDecodeTests:1` | 79 | 80 (`Tests/CheapshotPortableTests/MarkupDecodeTests.swift`) | #228 (`a63fa96d`) and #229 (`e5a2ec19`) raised it from 59 to 79, one short of the 80 methods now in the file; none of them skips or is platform-gated. |
| `scripts/test-floors/redact-portable/OutputNamingTests:1` | 22 | 23 (`Tests/CheapshotPortableTests/OutputNamingTests.swift`) | The floor was raised to 22 in PR #210 (`82bbc092`) at main's count. PR #185 (`218ee3fb`) then added `testPDFIsPlannableOnlyWhenAskedFor` (`Tests/CheapshotPortableTests/OutputNamingTests.swift:887`) without raising it. |

Not stale, though the static count is higher: LedgerMigrationResumeTests (floor 12, 14 methods).
Two of its tests `XCTSkip` on Windows
(`Tests/CheapshotPortableTests/LedgerMigrationResumeTests.swift:30-31`, `:135-136`), skipped tests
do not count toward a floor (`scripts/lib-test-floors.sh:45-48`), and this group gates only on
windows-core, so 12 is the most it can hold there; raising it to 14 would fail windows-core.

For the other 33 suites the floor equals the count each gate can see: the static count matches
exactly for 28, and the other five floors leave out tests that do not run on every platform or
skip by default: the Apple-only tests in FlatPDFCheckTests (39 methods), FlatPDFWriterTests (25),
JPEGScanVerifierTests (31) and MetadataScrubJPEGTests (29), and MaskDifferentialTests (22), whose
floor leaves out the three large-fuzz tests.

## Follow-ups

1. Raise the three stale floors after checking a windows-core log: LedgerTests 27 to 37,
   MarkupDecodeTests 79 to 80, OutputNamingTests 22 to 23. Leave LedgerMigrationResumeTests at 12. Each is a one-line edit
   in its own file, so the change does not conflict with another suite's floor
   (`scripts/lib-test-floors.sh:2-6`).
2. Add a cheap drift check that counts `func test` per suite and reports any floor below it,
   allowing for tests that skip or are compiled out on Windows (LedgerMigrationResumeTests). The
   over-floor warning is the only current signal, and the portable gate suppresses it on macOS by
   design (`scripts/check-redact-portable-tests.sh:34-40`), so a stale portable floor can sit
   unnoticed until Windows runs.
3. Tell PR authors to edit the suite's floor file in the PR that adds tests. The portable script's
   header already says this (`scripts/check-redact-portable-tests.sh:6-8`), but #182 and #185 each
   added tests without it, and #229 stopped one short.
4. Twelve portable suites have no floor file: BandsTests, BandsDifferentialTests, LayoutTests,
   LayoutPitchTests, LayoutMainOracleTests, TokensTests, TokensEdgeTests, ReadCoverageTests,
   ReadCoverageDifferentialTests, RedactionGapTests, OutputNameCounterTests and
   TokenRuleScalingMeasurementTests. A renamed or deleted suite there still passes test-core green.
   Consider a floor for any whose deletion would go unnoticed.
