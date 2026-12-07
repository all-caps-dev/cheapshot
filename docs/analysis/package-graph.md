# Package graph: targets, products and imports

Read-only notes for CHE-582. Everything below is taken from `Package.swift` and from
`^import ` lines in `Sources` and `Tests`. Built at origin/main 6f0ac742; reviewed against the
current tree origin/main e5a2ec19 (no cited line moved between the two). No source file was
changed to produce this.

## Summary

The package has seven targets: four source targets (`CheapshotPortable`,
`CheapshotCore`, `CheapshotCLI`, `cheapshot`) and three test targets
(`CheapshotPortableTests`, `CheapshotCoreTests`, `CheapshotCLITests`). The source targets
are declared at `Package.swift:11`, `Package.swift:23`, `Package.swift:30` and
`Package.swift:31`; the test targets at `Package.swift:12`, `Package.swift:32` and
`Package.swift:33`. Three products are
published: the `CheapshotPortable` library (`Package.swift:15`), the `CheapshotCore`
library (`Package.swift:36`) and the `cheapshot` executable (`Package.swift:37`).

The dependency chain is one direction, portable to core to cli to executable:
`CheapshotCore` depends on `CheapshotPortable`, `CheapshotCLI` depends on
`CheapshotCore`, and the `cheapshot` executable depends on `CheapshotCLI` and
`CheapshotCore`. Nothing depends upward, and no target depends on a test target.

Platform gating matters for reading the manifest. Everything after
`Package.swift:18` is inside `#if !os(Windows)`, so a Windows build sees only
`CheapshotPortable` and its tests (`Package.swift:19-21`). `CheapshotCore` links
Vision and PDFKit, and AppKit only on macOS (`Package.swift:27-28`). The manifest's
own comment says only `CheapshotCore` is meant to build for iOS
(`Package.swift:44-45`), but the manifest does not actually restrict `CheapshotCLI`
or `cheapshot` to macOS (see Follow-ups).

## Targets

| Target | Kind | Path | Declared dependencies | Manifest line |
|---|---|---|---|---|
| `CheapshotPortable` | library target | `Sources/CheapshotPortable` | none | `Package.swift:11` |
| `CheapshotPortableTests` | test target | `Tests/CheapshotPortableTests` | `CheapshotPortable`; resources `.copy("Golden")` | `Package.swift:12` |
| `CheapshotCore` | library target | `Sources/CheapshotCore` | `CheapshotPortable`; linker settings Vision, PDFKit, AppKit on macOS | `Package.swift:23-29` |
| `CheapshotCLI` | library target | `Sources/CheapshotCLI` | `CheapshotCore` | `Package.swift:30` |
| `cheapshot` | executable target | `Sources/cheapshot` | `CheapshotCore`, `CheapshotCLI` | `Package.swift:31` |
| `CheapshotCoreTests` | test target | `Tests/CheapshotCoreTests` | `CheapshotCore` | `Package.swift:32` |
| `CheapshotCLITests` | test target | `Tests/CheapshotCLITests` | `CheapshotCLI`, `CheapshotCore` | `Package.swift:33` |

Products, for completeness: `CheapshotPortable` library (`Package.swift:15`),
`CheapshotCore` library (`Package.swift:36`), `cheapshot` executable
(`Package.swift:37`). The two library products are Apple-only except
`CheapshotPortable`, which is outside the `#if !os(Windows)` block and is therefore
the only product a Windows build publishes.

## Dependency graph

Which target imports which, from the `^import ` lines in each directory:

- `cheapshot` (executable) imports `CheapshotCLI` at `Sources/cheapshot/Cheapshot.swift:2`.
  It does not import `CheapshotCore` even though the manifest declares it.
- `CheapshotCLI` imports `CheapshotCore` from all six sources:
  `Sources/CheapshotCLI/CLIIO.swift:2`, `Options.swift:2`, `Output.swift:2`,
  `RedactCommand.swift:32`, `Runner.swift:4`, `Warm.swift:11`. It also imports Apple
  and system modules directly: AppKit (`Runner.swift:2`), CryptoKit (`Runner.swift:3`),
  Darwin (`RedactCommand.swift:34`) and Foundation in every file.
- `CheapshotCore` imports `CheapshotPortable` at `Sources/CheapshotCore/Redact/Redact.swift:38`,
  `Redact/RedactOCR.swift:4`, `Redact/RedactPDF.swift:27` and `Redact/Verify.swift:17`,
  and re-exports it so `import CheapshotCore` still sees the portable API
  (`Sources/CheapshotCore/Exports.swift:3`). Its other imports are Apple frameworks and
  system libraries: Vision (`OCR/OCR.swift:2`), PDFKit (`PDF/PDFLayerBoxes.swift:2`,
  `PDF/PDFSource.swift:2`, `Redact/RedactPDF.swift:24`), ImageIO and CoreGraphics in the
  image, mask, PDF and verify paths, UniformTypeIdentifiers (`Mask/Masker.swift:10`,
  `Pipeline/Pipeline.swift:11`), AppKit (`Clipboard/Clipboard.swift:3`,
  `OCR/ImageLoader.swift:10`, `PDF/PDFSource.swift:7`), UIKit (`PDF/PDFSource.swift:9`),
  CryptoKit (`PDF/PDFSource.swift:3`, `Redact/Publish.swift:40`, `Redact/Redact.swift:37`,
  `Redact/RedactPDF.swift:25`), zlib (`Redact/ImageMetadata.swift:19`), Dispatch
  (`OCR/VisionGate.swift:15`) and Darwin (`Redact/Publish.swift:42`, `Redact/Redact.swift:40`).
- `CheapshotPortable` imports no package module. It imports Foundation in every source
  and conditionally imports CoreGraphics where it exists (`OCR/Bands.swift:4-6`,
  `OCR/Layout.swift:4-6`, `OCR/ReadCoverage.swift:4-6`) and WinSDK on Windows
  (`Ledger/Ledger.swift:2-4`). Those conditionals are what make the Windows-only build
  at `Package.swift:18-21` viable.
- `CheapshotPortableTests` uses `@testable import CheapshotPortable` in every test file
  except the frozen copy `Tests/CheapshotPortableTests/Frozen/MarkupDecodeMainE59E3E2.swift`,
  which imports only Foundation (line 9); for example `Tests/CheapshotPortableTests/GoldenTests.swift:2` and
  `Tests/CheapshotPortableTests/RedactorTests.swift:2`. It imports no other package target.
- `CheapshotCoreTests` uses `@testable import CheapshotCore` throughout and also imports
  `CheapshotPortable` in fifteen files, for example
  `Tests/CheapshotCoreTests/VerifyTests.swift:13`,
  `Tests/CheapshotCoreTests/MaskDifferentialTests.swift:44` and
  `Tests/CheapshotCoreTests/Frozen/MaskerMainCE8487D.swift:13`.
- `CheapshotCLITests` uses `@testable import CheapshotCLI` in most files and imports
  `CheapshotCore` in eighteen (`ClipboardModeTests.swift:6`, `ClipboardOutTests.swift:6`,
  `ClipboardTests.swift:4`, `JSONNonFiniteTests.swift:7`, `LedgerViaTests.swift:6`,
  `LegacyCLI.swift:17`, `LineJSONEdgeTests.swift:4`, `MaskTests.swift:9`,
  `OptionsTests.swift:269`, `PipelineParityTests.swift:19`, `RedactCommandPDFTests.swift:16`,
  `RedactCommandTests.swift:23`, `RulesFlagsTests.swift:5`, `RunnerTests.swift:7`,
  `StripMetadataTests.swift:12`, `UsageTextTests.swift:3`, `VisionWarmUp.swift:17`,
  `WarmTests.swift:6`; some of those are `@testable`, some plain). It also imports
  `CheapshotPortable` once, at `Tests/CheapshotCLITests/LedgerMigrateResumeCLITests.swift:3`.

## Follow-ups

1. The manifest comment at `Package.swift:4-7` says `CheapshotPortable` "imports
   Foundation only". That is not quite true: three portable files conditionally import
   CoreGraphics (`OCR/Bands.swift:4-6`, `OCR/Layout.swift:4-6`,
   `OCR/ReadCoverage.swift:4-6`). The conditionals keep Windows working, so the code is
   fine, but the comment should say "Foundation, plus CoreGraphics where it exists" so a
   future Windows port does not read the comment as a promise.
2. Two test targets import a module they do not declare. `CheapshotCoreTests` imports
   `CheapshotPortable` in fifteen files while its manifest dependency is only
   `CheapshotCore` (`Package.swift:32`), and `CheapshotCLITests` imports
   `CheapshotPortable` at `Tests/CheapshotCLITests/LedgerMigrateResumeCLITests.swift:3`
   while its dependencies are `CheapshotCLI` and `CheapshotCore` (`Package.swift:33`).
   SwiftPM puts transitive modules on the search path, so both build today, but the
   declarations do not match use. Adding the dependency explicitly would make a future
   change to the core-to-portable edge fail loudly instead of silently.
3. The executable target `cheapshot` declares `CheapshotCore` (`Package.swift:31`) but
   its only source imports just Foundation and `CheapshotCLI`
   (`Sources/cheapshot/Cheapshot.swift:1-2`). `CheapshotCLI` already depends on
   `CheapshotCore`, so the extra edge is redundant. It is harmless, but dropping it would
   make the manifest match the source.
4. The manifest comment says only `CheapshotCore` is meant to build on iOS
   (`Package.swift:44-45`), yet `CheapshotCLI` and `cheapshot` are listed for every
   non-Windows platform, and `CheapshotCLI` imports AppKit unconditionally at
   `Sources/CheapshotCLI/Runner.swift:2` while declaring no linker settings of its own
   (`Package.swift:30`). An app that depends only on the `CheapshotCore` product is not
   affected, but building every target of the package for iOS would hit that AppKit import. If
   the CLI targets really are macOS only, gate them on `.macOS` (or `#if os(macOS)`)
   rather than on `!os(Windows)` alone; if they are meant to build for iOS, the AppKit
   import in `Runner.swift` needs a conditional.
5. No target declares a `path:` override, so every target maps to the directory named
   after it, which matches the tree. Nothing to do here; recorded so the next reader does
   not look for one.
