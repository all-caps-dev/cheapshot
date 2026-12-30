---
title: Credits
description: Everything cheapturn stands on, with links. Dependencies, tools, prior art, and borrowed ideas.
---

## Built with

- Models: Fable, Opus, Astra, Sol, DeepSeek, GLM 5.3 Flash.
- [Claude Code](https://claude.com/claude-code) and the [superpowers](https://github.com/obra/superpowers) skills (brainstorming, writing-plans, subagent-driven-development).
- [T3 Code](https://t3.codes/), where the agent threads ran.
- [Perplexity](https://www.perplexity.ai/) for the five spec research questions.
- [Homebrew](https://brew.sh/) for distribution. [mislav/bump-homebrew-formula-action](https://github.com/mislav/bump-homebrew-formula-action) updated the tap up to v0.6.5.
- [1Password](https://1password.com/) for SSH commit signing.

## Runs on

- [Apple Vision](https://developer.apple.com/documentation/vision) for on-device text recognition (`VNRecognizeTextRequest`).
- [PDFKit](https://developer.apple.com/documentation/pdfkit) for the PDF text lane.
- [CryptoKit](https://developer.apple.com/documentation/cryptokit) for `source.sha256`.
- [AppKit](https://developer.apple.com/documentation/appkit) on macOS for the clipboard, the image loader's fallback and the PDF text layer's fonts.
- [CoreGraphics](https://developer.apple.com/documentation/coregraphics) for the image and PDF drawing paths.
- [ImageIO](https://developer.apple.com/documentation/imageio) for reading and writing image files.
- [UniformTypeIdentifiers](https://developer.apple.com/documentation/uniformtypeidentifiers) for the image type checks.
- [UIKit](https://developer.apple.com/documentation/uikit) in the iOS build of the core library (the iOS core CI job), where it stands in for AppKit's fonts in the PDF text lane.
- [zlib](https://zlib.net/) by Jean-loup Gailly and Mark Adler for the PNG pixel stream in redaction: strict inflate, re-deflate and CRC-32. The system copy, not linked in `Package.swift`.
- [FFmpeg](https://ffmpeg.org/) for scene detection in `--video` (`select`, `mpdecimate`, `metadata`, `-fps_mode vfr`).
- [jq](https://jqlang.org/) and [Perl](https://www.perl.org/) in the plugin hooks. Homebrew installs jq with cheapturn; Perl comes with macOS.
- [Swift](https://www.swift.org/) and [Swift Package Manager](https://www.swift.org/documentation/package-manager/).
- [XCTest](https://developer.apple.com/documentation/xctest).
- [Docling](https://github.com/docling-project/docling), with its [RapidOCR](https://github.com/RapidAI/RapidOCR) engine on [ONNX Runtime](https://onnxruntime.ai/), for the companion script `scripts/docling-save`. Not linked into the cheapturn binary.

## Docs site

- [Astro](https://astro.build/) and [Starlight](https://starlight.astro.build/).
- [lucode-starlight](https://www.npmjs.com/package/lucode-starlight) 1.0.0, the theme.
- [ryanilano/subfolio-astro-docs](https://github.com/ryanilano/subfolio-astro-docs) for the config and Pages workflow.
- [withastro/action](https://github.com/withastro/action) builds and uploads the site.
- [actions/deploy-pages](https://github.com/actions/deploy-pages) publishes it to GitHub Pages.
- [actions/checkout](https://github.com/actions/checkout) in every workflow, with [actions/setup-node](https://github.com/actions/setup-node), [actions/setup-dotnet](https://github.com/actions/setup-dotnet) and [compnerd/gha-setup-swift](https://github.com/compnerd/gha-setup-swift) for the test jobs.
- [anthropics/claude-code-action](https://github.com/anthropics/claude-code-action) for the pull request reviews.

## MCP server

- [@modelcontextprotocol/sdk](https://www.npmjs.com/package/@modelcontextprotocol/sdk), the server and stdio transport behind `cheapturn-mcp`.
- [zod](https://zod.dev/) for the tool argument schemas.
- [Node.js](https://nodejs.org/) 22 or later, the server's runtime floor (`engines.node`).
- [typescript](https://www.typescriptlang.org/) and [@types/node](https://www.npmjs.com/package/@types/node) for the build.

## Distribution

- [GitHub Actions](https://github.com/features/actions) builds, tests, signs, and notarizes.
- [GitHub Pages](https://pages.github.com/) hosts the docs site.
- [GitHub Releases](https://docs.github.com/en/repositories/releasing-projects-on-github) carries the notarized zip.
- [softprops/action-gh-release](https://github.com/softprops/action-gh-release) creates the release the docs link to.
- [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) with `notarytool`.

## Prior art and neighbours

- [mac-ocr](https://github.com/privatenumber/mac-ocr) by privatenumber: the closest neighbour, and the source of the "save vision tokens" framing.
- [ocrmac](https://github.com/straussmaximilian/ocrmac), [macos-vision-ocr](https://github.com/bytefer/macos-vision-ocr), [ocrtool-mcp](https://github.com/ihugang/ocrtool-mcp), [Peekaboo](https://github.com/openclaw/Peekaboo).
- [Maus](https://www.mausformac.com/), [Supamaus Lite](https://lite.supamaus.com/), Redaktr: the Mac apps in the same space.
- [Presidio Image Redactor](https://github.com/microsoft/presidio/tree/main/presidio-image-redactor), [agent-sweep](https://github.com/Ishannaik/agent-sweep), [Strac MCP DLP](https://github.com/strac-io/strac-mcp-dlp).
- [ffmpeg-skill](https://github.com/MastroMimmo/ffmpeg-skill) by MastroMimmo, and [ffmpeg-analyse-video-skill](https://github.com/fabriqaai/ffmpeg-analyse-video-skill).

## Ideas borrowed

- Indentation from bounding boxes: [nikl, "We fine-tuned our OCR to read code"](https://dev.to/nikl/we-fine-tuned-our-ocr-to-read-code-heres-what-it-took-and-what-broke-4jb8) and the Tesseract discussion in [tesseract#2071](https://github.com/tesseract-ocr/tesseract/issues/2071).
- Markdown plus a JSON sidecar as the LLM payload: [Docling](https://github.com/docling-project/docling), [Marker](https://github.com/datalab-to/marker), [MinerU](https://github.com/opendatalab/MinerU), [olmOCR](https://github.com/allenai/olmocr), [Unstructured](https://docs.unstructured.io/open-source/concepts/document-elements), [Reducto](https://docs.reducto.ai/parse/overview), [Chunkr](https://github.com/lumina-ai-inc/chunkr).
- Token-format measurements: [formatarc, Markdown vs HTML for LLMs](https://formatarc.com/en/blog/markdown-vs-html-for-llms/) and [improvingagents.com, best input data format](https://www.improvingagents.com/blog/best-input-data-format-for-llms/).
- Frame dedupe by text hash: [US patent 11582509](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/11582509).
- Apple's document APIs: [RecognizeDocumentsRequest](https://developer.apple.com/documentation/vision/recognizedocumentsrequest), [DocumentObservation](https://developer.apple.com/documentation/vision/documentobservation), [WWDC25 session 272](https://developer.apple.com/videos/play/wwdc2025/272/), [VNGenerateImageFeaturePrintRequest](https://developer.apple.com/documentation/vision/vngenerateimagefeatureprintrequest), [AVAssetImageGenerator](https://developer.apple.com/documentation/avfoundation/avassetimagegenerator).

## Demand signals that shaped the product

- [anthropics/claude-code#27869](https://github.com/anthropics/claude-code/issues/27869) and [#16592](https://github.com/anthropics/claude-code/issues/16592).
- [openai/codex#33235](https://github.com/openai/codex/issues/33235).
- [Freshmii, screenshot redactor](https://freshmii.com/tools/screenshot-redactor/).
