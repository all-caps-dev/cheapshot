# CheapshotPortable portability notes: Apple-only API uses

Read-only survey of `Sources/CheapshotPortable/`, checked against the current tree origin/main `6f0ac742`, written for CHE-573. Nothing
in the target changed. The question: which Apple frameworks, `#if os` switches, `Range(_:in:)` calls
and file-system assumptions sit inside code that is meant to build on Windows, and is each one
guarded.

## Summary

The portable target is clean at the framework level. Its only imports besides Foundation are
CoreGraphics, each behind `#if canImport(CoreGraphics)`, and WinSDK, behind `#if os(Windows)`
(`Ledger/Ledger.swift:2-4`). There is no `import Vision`,
`import ImageIO`, `import AppKit`, `import UIKit` or `import PDFKit` anywhere under
`Sources/CheapshotPortable`. Those live in `CheapshotCore`, which `Package.swift` leaves out of the
manifest on Windows (`Package.swift:18-20`).

The one platform split in source is deliberate: `Ledger.swift` has three `#if os(Windows)` regions,
all guarded, one importing WinSDK and two choosing a Windows path or append implementation. No
`#if os(macOS)` appears in the target.

The known Foundation divergence, `Range(_:in:)` returning nil for a span that starts or ends inside a
Character on corelibs (Linux, Windows), is handled without a compile guard: `Redactor` converts spans
through its own `characterAligned` instead of `Range(_:in:)`, on every platform, so the widening is
the same on macOS and Windows. `NSRange(_:in:)`, the String-to-NSRange direction, is used directly
and is supported by corelibs.

The Windows CI job (`windows-core`) builds the target and runs the redaction, ledger, redact-portable
and output-naming suites with per-suite floors. The aggregate macOS `test` job does not need it
(`.github/workflows/ci.yml:170`); which checks branch protection requires cannot be read from the tree.
Layout and token suites run there but are explicitly non-gating, and the OCR probe is non-gating too.

TLDR: one Apple framework (CoreGraphics) is imported, always behind `canImport`; the ledger's Windows
branch is fully guarded; no Vision, ImageIO or AppKit is reachable from the portable target.

## Hits

Every hit below is in `Sources/CheapshotPortable`. "Guarded" means a conditional-compilation or
runtime platform switch surrounds it; "unguarded" means the code compiles and runs unchanged on
Windows, and is called out only where that is a portability risk.

| Hit | Location | Guarded? |
|---|---|---|
| `import CoreGraphics` | `OCR/ReadCoverage.swift:5` | Yes, `#if canImport(CoreGraphics)` at `OCR/ReadCoverage.swift:4-6` |
| `import CoreGraphics` | `OCR/Bands.swift:5` | Yes, `#if canImport(CoreGraphics)` at `OCR/Bands.swift:4-6` |
| `import CoreGraphics` | `OCR/Layout.swift:5` | Yes, `#if canImport(CoreGraphics)` at `OCR/Layout.swift:4-6` |
| CoreGraphics `minX`/`maxX`/`minY` read of `CGRect` | `OCR/Layout.swift:131-135` | Yes, `#if canImport(CoreGraphics)` picks CoreGraphics edges, `#else` uses `storedEdges` (`OCR/Layout.swift:140-148`) |
| `import WinSDK` | `Ledger/Ledger.swift:3` | Yes, `#if os(Windows)` at `Ledger/Ledger.swift:2-4` |
| `Platform.current` returns `.windows` | `Ledger/Ledger.swift:191-195` | Yes, `#if os(Windows)` / `#else` |
| `CreateFileW` append path vs POSIX `open` append | `Ledger/Ledger.swift:327-356` | Yes, `#if os(Windows)` at `327`, `#else` at `350` |
| `CGRect`/`CGFloat` values in layout, band and coverage code | `OCR/Layout.swift:11,16,19-21,46,49,64,69,72,82,84,89,94,100,106,130,140,171,177,194,229,235,248,257,291,297,377`; `OCR/Bands.swift:23,47-48,90,95,194,196,205,213,218`; `OCR/ReadCoverage.swift:15,24,26,29,39,43,52,62,65,69-70` | Unguarded, intentionally: the files' headers (`OCR/Layout.swift:2-3`, `OCR/Bands.swift:2-3`, `OCR/ReadCoverage.swift:2-3`) state that `CGRect` and `CGFloat` come from Foundation itself on Windows and Linux, so no import or guard is needed there |
| `NSRange(_:in:)` String-to-NSRange conversion | `Redaction/Redactor.swift:92,104,106,327,502` | Unguarded; `NSRange(_:in:)` is provided by corelibs Foundation, so it builds on Windows |
| `Range(_:in:)` NSRange-to-String conversion | replaced by `Redaction/Redactor.swift:559-580` (`characterAligned`), called at `Redaction/Redactor.swift:106,505,537,677` | Unguarded on purpose: the comment at `Redaction/Redactor.swift:552-558` records that corelibs `Range(_:in:)` returns nil for a span inside a Character, so the code widens to Character boundaries itself on every platform rather than calling it |
| `NSString` bridging (`text as NSString`, `NSString(string:)`) | `Redaction/Redactor.swift:523,587,634,700`; `Redaction/CookieChain.swift:398` | Unguarded; `NSString` exists in corelibs Foundation, but substring and UTF-16 behaviour are a known parity risk (see Follow-ups) |
| `NSRegularExpression` and its matches | `Redaction/Redactor.swift:19,43,632,639,646,688,695,701`; `Redaction/CookieChain.swift:392,396-401`; `Redaction/Rule.swift:12,48` (`NSRegularExpression.Options`); `Redaction/RuleFile.swift:189-190` | Unguarded; corelibs backs it with ICU, so it builds on Windows. The Windows CI job is the parity proof (see Guards and CI) |
| `String` regex through `.regularExpression` options | `Redaction/Validators.swift:213`; `Redaction/MarkupDecode.swift:1148` | Unguarded; the comment at `Redaction/Validators.swift:232-236` records that Apple's `String.range(of:options: .regularExpression)` tolerates some invalid escapes that `NSRegularExpression` (and so Windows Foundation) rejects, and a rejected pattern silently never matches. `ValidatorsTests` compiles every `referenceShapes` pattern with `NSRegularExpression` (`Tests/CheapshotPortableTests/ValidatorsTests.swift:86-90`), and that suite gates on Windows |
| Ledger path hardcodes `Library/Application Support` | `Ledger/Ledger.swift:176-184` (`resolveURL`) | Unguarded; this is the macOS rule only. The Windows-aware path is `Ledger.location(platform:)` at `Ledger/Ledger.swift:209-232`, which selects `%LOCALAPPDATA%` for `.windows`. `resolveURL` is called only from `Sources/CheapshotCLI/Runner.swift:240` and `Sources/CheapshotCore/Pipeline/Pipeline.swift:31`, and neither target builds on Windows |
| Windows path join, `\\?\` long-path prefix, Win32 normalisation | `Ledger/Ledger.swift:234-245` (`windowsJoin`), `:249-258` (`windowsExtended`) and `windowsNormalized` from `:261` | Unguarded pure-string code; it is only reached from the `.windows` branch, so it is inert on Apple platforms and still unit-tested there |
| Migration TSV directory under `NSHomeDirectory()` | `Ledger/LedgerMigration.swift:5-6` | Unguarded; `NSHomeDirectory()` and `FileManager` are corelibs Foundation, and `LedgerMigrationAtomicTests` passed in `windows-core` (`.github/workflows/ci.yml:226-227`) |
| `FileManager` and `Data(contentsOf:)` file, directory and read calls | `Ledger/LedgerMigration.swift:17,24,52,57,60,105,115`; `Ledger/Ledger.swift:326,360,371-372` | Unguarded; `FileManager` is corelibs Foundation. Path forms differ on Windows, which the ledger handles through `windowsJoin`/`windowsExtended`, not through these calls |
| `CGImage` | only a comment in `Redact/ImageFormat.swift:9` | No code use in the portable target; the encoders that own `CGImage` are in `CheapshotCore` |

Commands used for the "no Vision, ImageIO, AppKit" finding, run from the worktree root. The first
lists every line holding the word `import`, so any other module or an access-level or scoped import
would show:

```
grep -rnw 'import' Sources/CheapshotPortable | grep -v 'import Foundation$'
```

Apart from comments and one string literal (`Redaction/Validators.swift:228`, `"import.meta"`), that
returned only `Ledger/Ledger.swift:3` (`WinSDK`) and the three `CoreGraphics` imports above.

```
grep -rn '#if os' Sources/CheapshotPortable
```

That returned only `Ledger/Ledger.swift:2`, `:191` and `:327`, all `#if os(Windows)`.

```
grep -rn '#if canImport' Sources/CheapshotPortable
```

That returned the four `canImport(CoreGraphics)` sites listed in the table.

## Guards and CI

`Package.swift` keeps the portable target in the manifest on every platform (`Package.swift:10-16`)
and wraps every Apple-only target in `#if !os(Windows)` (`Package.swift:18-39`). Its header states
the split: portable code imports Foundation only, and `CheapshotCore` holds Vision, PDFKit, ImageIO
and AppKit/UIKit (`Package.swift:5-6`). `platforms` declares macOS 13 and iOS 17, with a comment that
Windows has no entry (`Package.swift:44-46`). The Apple targets' linker settings name Vision,
AppKit (macOS only) and PDFKit (`Package.swift:27-28`), none of which the portable target links.

`.github/workflows/ci.yml` has two Windows jobs:

- `windows-core` (`ci.yml:186-241`) runs on `windows-latest` with a 30-minute timeout. It builds
  `CheapshotPortable` (`ci.yml:209`), then runs `scripts/check-redaction-tests.sh` (`ci.yml:216`)
  for the golden cases, redactor, validators, rule files and ledger suites, and
  `scripts/check-redact-portable-tests.sh` (`ci.yml:224`) for the decision table, blank check, image
  formats, defaults, JPEG and PNG scrubbers, JPEG scan verifier and output naming (plus the flat PDF
  check and writer suites in `scripts/test-floors/redact-portable/`), each with a per-suite floor. Both scripts fail when a suite does not run, so a renamed or compiled-out suite
  cannot pass by matching nothing.
- The layout and token suites run on Windows with `continue-on-error: true` (`ci.yml:228-230`), and
  the Windows.Media.Ocr probe is also non-gating (`ci.yml:239-241`). The header comment says the job
  gates on redaction, ledger and the redact-portable floors, and that layout and tokens report only
  (`ci.yml:181-185`).

`windows-cookie-fuzz` (`ci.yml:248`) is the Cookie differential fuzz under Windows ICU, split out of
`windows-core` to stay inside its timeout, and it is gating. The macOS `test` aggregate job does not
need either Windows job (`ci.yml:170`), so a Windows regression shows as its own check, not as a
failure of the `test` check. Whether branch protection requires the Windows checks is a repo
setting the tree does not show.

The portable test floors are the bridge between source and CI: `scripts/check-redact-portable-tests.sh`
reads `scripts/test-floors/redact-portable/` and drops the Cookie differential fuzz from the Windows
count because that suite runs in `windows-cookie-fuzz` there. A floor counts only tests that build on
Windows, so moving a test behind an Apple-only guard requires lowering its floor, as the script's
header comment says.

## Follow-ups

1. `Ledger.resolveURL` (`Ledger/Ledger.swift:176-184`) is still the macOS-only path rule and takes no
   platform argument. It is safe today because its two callers live in targets that do not build on
   Windows (`Sources/CheapshotCLI/Runner.swift:240`, `Sources/CheapshotCore/Pipeline/Pipeline.swift:31`).
   If either target ever builds on Windows, those callers must move to `Ledger.location(platform:)`.
2. `NSString` bridging in `Redactor.swift:523,587,634,700` and `CookieChain.swift:398` is portable in
   the sense that it compiles, but substring and UTF-16 semantics are where corelibs and Darwin are
   most likely to drift. The widened-span case through `foundText` (`Redactor.swift:586-588`) is
   already pinned by `RedactorTests.testRegexHitEndingInsideACharacterWidensAndKeepsItsValidator`
   (`Tests/CheapshotPortableTests/RedactorTests.swift:721-731`) and `testCharacterAlignedWidensToCharacterBoundaries`
   (`:656-660`), and `RedactorTests` is in the gating Windows floors (`scripts/test-floors/redaction/`).
   No new test is needed; keep those suites gating on Windows.
3. `NSRegularExpression` depends on ICU on Windows. `Validators.swift:232-236` notes that Apple's
   `String` regex path tolerates some invalid escapes that `NSRegularExpression` and Windows
   Foundation reject. Rule-file loading and the built-in rules are already gating on Windows
   (`RuleFileTests`, `RuleFileV2Tests`, `RuleFileErrorTextTests`, `GoldenRulesTests`, `ValidatorsTests` in
   `scripts/test-floors/redaction/`), and the Cookie differential fuzz covers the Cookie patterns. The
   small gap left: `MarkupDecode.maskPattern` (`MarkupDecode.swift:1144`, used at `:1148`) and the
   inline `fullMatch` patterns at `Validators.swift:207-208` go through the `String`
   `.regularExpression` path and no test compiles them with `NSRegularExpression`. All three read as
   plain valid ICU today, so this is low risk; adding them to `ValidatorsTests`' strict-compile loops
   would close it.
4. Layout and token suites are non-gating on Windows (`ci.yml:228-230`). The CoreGraphics-absent
   `storedEdges` path (`OCR/Layout.swift:140-148`) is exercised by the macOS oracle test named in its
   comment, but the Windows layout run is advisory only, so a layout regression on Windows would not
   fail CI.
5. `OutputNaming` handles paths with `lastPathComponent`, `pathExtension` and `standardizedFileURL`
   (`Redact/OutputNaming.swift:335-337,368`). It is in the gating Windows floors, and names with a
   backslash, a drive letter or a stream suffix (`a\b.png`, `C:x.png`, `x.png:stream`) are already
   refused as text on every platform (`Tests/CheapshotPortableTests/OutputNamingTests.swift:327-329`),
   with a Windows-aware branch for the path forms (`:339-342`). What no test pins is a full Windows
   folder path (`C:\...` or UNC) as the `--out-dir` folder; that would be the one addition.
6. No `#if os(macOS)` guard exists in the portable target. Apple-framework code belongs in
   `CheapshotCore` (`Package.swift:4-6`); if a platform switch ever has to land in the portable
   target, it must be `#if os(macOS)`, never `#if canImport(AppKit)`, which
   `scripts/check-no-canimport-appkit.sh:2-3,11-14` fails on (Mac Catalyst can import AppKit but not use it).
