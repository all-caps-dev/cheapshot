# Docs check: docs/credits.md against Package.swift and mcp/package.json

Read-only check for CHE-616, built at origin/main `a63fa96d`; current tree origin/main `e5a2ec19` (none of `Package.swift`, `mcp/package.json`, `mcp/package-lock.json`, `docs/credits.md` or the cited imports changed between the two, so every line below holds at both). It compares `docs/credits.md` with the dependency declarations in `Package.swift`, `mcp/package.json` and `mcp/package-lock.json`, plus `LICENSE` and `mcp/LICENSE`. No `Package.resolved` exists anywhere in the tree, because the Swift package declares no external package dependencies. Nothing else changed; this file is advisory and edits no source, test or doc file.

## Summary

- `Package.swift` declares no external SwiftPM package dependency. Its only `dependencies:` entries are internal target links (CheapshotCore to CheapshotPortable, the CLI and executable to CheapshotCore, the test targets to their subjects). There is nothing for a `Package.resolved` to pin, and none is present.
- The Swift dependencies that are real are the three system frameworks in `Package.swift` `linkerSettings`: Vision, AppKit and PDFKit. Credits covers Vision (`docs/credits.md:7`) and PDFKit (`docs/credits.md:8`) but not AppKit.
- The code also imports CryptoKit, ImageIO, CoreGraphics, UniformTypeIdentifiers, UIKit (the iOS branch) and the system zlib library. Credits covers CryptoKit (`docs/credits.md:9`) and omits the other five. zlib is the one third-party library in that list (`Sources/CheapshotCore/Redact/ImageMetadata.swift:19`, the PNG pixel stream).
- `mcp/package.json` has four declared packages. The two runtime dependencies are credited: `@modelcontextprotocol/sdk` at `docs/credits.md:33` and `zod` at `docs/credits.md:34`, and both resolved versions in `mcp/package-lock.json` match the ranges. The two devDependencies, `@types/node` and `typescript`, are absent.
- The MCP server's Node runtime floor (`engines.node` `>=22`) is absent from credits. It is a runtime requirement, not a package, and is listed for completeness.
- No credited version is stale. `lucode-starlight` 1.0.0 at `docs/credits.md:25` matches `site/package-lock.json`, and the two npm runtime ranges match their locks.
- License is consistent: root `LICENSE` and `mcp/LICENSE` are both MIT, and `mcp/package.json:5` declares MIT. Credits does not name the license; that is not a dependency gap.

## Credited

- **Vision** (`Package.swift:27`, linked framework; imported in `Sources/CheapshotCore/OCR/OCR.swift:2`): `docs/credits.md:7`.
- **PDFKit** (`Package.swift:28`, linked framework; imported in `Sources/CheapshotCore/PDF/PDFSource.swift:2`): `docs/credits.md:8`.
- **CryptoKit** (imported in `Sources/CheapshotCore/PDF/PDFSource.swift:3`, `Sources/CheapshotCore/Redact/Redact.swift:37` and others): `docs/credits.md:9`.
- **XCTest** (test targets `Package.swift:12`, `:32`, `:33`): `docs/credits.md:12`.
- **Swift and Swift Package Manager** (the manifest and build tool): `docs/credits.md:11`.
- **@modelcontextprotocol/sdk** `^1.30.0` (`mcp/package.json:19`; lock resolves 1.30.0): `docs/credits.md:33`.
- **zod** `^3.25.76` (`mcp/package.json:20`; lock resolves 3.25.76): `docs/credits.md:34`.

## Missing or stale

- **AppKit**: absent. It is a linked framework in `Package.swift:27` (macOS only) and is imported in `Sources/CheapshotCLI/Runner.swift:2`, `Sources/CheapshotCore/Clipboard/Clipboard.swift:3`, `Sources/CheapshotCore/OCR/ImageLoader.swift:10` and `Sources/CheapshotCore/PDF/PDFSource.swift:7`.
- **ImageIO**: absent. Imported in `Sources/CheapshotCore/Redact/Redact.swift:36`, `Sources/CheapshotCore/Redact/ImageEncoder.swift:35`, `Sources/CheapshotCore/Redact/ImageMetadata.swift:18`, `Sources/CheapshotCore/Redact/Verify.swift:16`, `Sources/CheapshotCore/Redact/RedactPDF.swift:23`, `Sources/CheapshotCore/Redact/JPEGExit.swift:24`, `Sources/CheapshotCore/OCR/ImageLoader.swift:8`, `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:6` and `Sources/CheapshotCore/Mask/Masker.swift:9`.
- **CoreGraphics**: absent. Imported across the pipeline, OCR, PDF, redaction and video sources, including `Sources/CheapshotCore/Pipeline/Pipeline.swift:10` and `Sources/CheapshotCore/Video/FrameSource.swift:2`.
- **UniformTypeIdentifiers**: absent. Imported in `Sources/CheapshotCore/Pipeline/Pipeline.swift:11`, `Sources/CheapshotCore/Redact/ImageEncoder.swift:36`, `Sources/CheapshotCore/Redact/RedactPDF.swift:26` and `Sources/CheapshotCore/Mask/Masker.swift:10`.
- **zlib**: absent. Imported in `Sources/CheapshotCore/Redact/ImageMetadata.swift:19` for the PNG pixel stream (strict inflate, re-deflate, CRC-32). It is the system copy of a third-party library (not linked in `Package.swift`), so it is the strongest credit gap here.
- **UIKit**: absent. Imported in `Sources/CheapshotCore/PDF/PDFSource.swift:9` on the iOS branch, the counterpart of AppKit. Lower priority: iOS is the platform of the planned app, not the CLI (`Package.swift:43` to `Package.swift:44`).
- **@types/node** `^22.19.0` (`mcp/package.json:23`, devDependency; lock resolves 22.20.2): absent.
- **typescript** `^5.9.0` (`mcp/package.json:24`, devDependency; lock resolves 5.9.3): absent.
- **Node.js `>=22`** (`mcp/package.json:12`, `engines.node`): absent. Runtime requirement, not a package.
- **Package.resolved**: absent from the repository. Not a gap: with no external SwiftPM dependencies there is nothing to resolve.

## Follow-ups

- Add zlib (https://zlib.net/, Jean-loup Gailly and Mark Adler) to the "Runs on" list in `docs/credits.md`, since it is third-party code the PNG path depends on.
- Add AppKit, ImageIO, CoreGraphics and UniformTypeIdentifiers (and UIKit once the iOS app ships) to the "Runs on" list, each with its Apple developer documentation link, next to Vision, PDFKit and CryptoKit.
- Add `@types/node` and `typescript` to the "MCP server" list as build-time dependencies, and a Node.js `>=22` runtime line. These are dev and runtime requirements, not shipped code, so a single line under the existing MCP section is enough.
- `site/package.json` is outside this check's scope but adjacent to the "Docs site" section: its devDependencies `@astrojs/check` `^0.9.9` and `typescript` `^6.0.3` are also uncredited. Add them if the credits page is meant to cover every manifest.
- The transitive packages behind `@modelcontextprotocol/sdk` (for example `@hono/node-server` and `hono` in `mcp/package-lock.json`) are not named in credits. Crediting direct dependencies only is a reasonable line to hold; note it in the page's intro so a reader does not read the list as a full bill of materials.
- Credits does not state the project's MIT license. The LICENSE files carry it; a one-line "License: MIT" pointer under the intro would make the page self-contained.
