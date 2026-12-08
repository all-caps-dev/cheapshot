# External binary inventory

Read-only inventory of the external binaries this repo calls or expects, built against origin/main `a63fa96d`; every citation is given as it is in the current tree, origin/main `e5a2ec19`, where #230 rewrote the README lead and #231 added four lines near the top of both plugin hooks. No file other than this report changed.

Scope: `Sources/`, `scripts/`, `plugin/`, `mcp/src/`, `packaging/`, `ci/`, `.github/workflows/`, `Makefile` and `README.md`. Standard POSIX tools (`sh`, `sed`, `awk`, `tr`, `grep`, `mktemp`, `cp`, `rm`, `find`, `date`, `id`, `basename`, `dirname`, `cut`, `head`, `tail`, `cat`, `printf`) are used throughout and are not listed as rows; every row below is a tool a user, contributor or CI runner must supply separately.

## Summary

- The repo calls two companion tools at runtime: ffmpeg for `--video` (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:116`) and docling for `scripts/docling-save:74`. Both are checked by the code that calls them, and both are documented in the README.
- The cheapshot binary itself is an external dependency of the plugin and the MCP server. The plugin checks for it on PATH before every run; the MCP server spawns `cheapshot` or `CHEAPSHOT_BIN` and returns an install hint when it is missing.
- jq is required by the Claude Code Read hook and status line, and the Homebrew formula depends on it (`packaging/homebrew/cheapshot.rb:8`). Since #230 the README names it once, as something brew installs (`README.md:15`); the from-source route (`README.md:36-38`) still does not say the plugin needs jq. The docs site covers it fully.
- exiftool is required by `scripts/check-mask.sh` and installed by CI, but it appears in no README or docs-site page. Its only documentation is a comment in the check script.
- No workflow installs ffmpeg. `FFmpegFrameSourceTests` skips its real-frame cases when ffmpeg is absent (`Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:20`), so a green CI run does not prove the video path ran.
- The `checks` job runs `scripts/check-docling-save.sh` with a fake `docling` (`scripts/check-docling-save.sh:15`), so CI proves the packaging script, not the real Docling call.
- Version floors: macOS 13 is documented (`README.md:37`) and enforced on the built binary by `make check` (`Makefile:36-38`, run in CI as `make build check` at `.github/workflows/ci.yml:70`). Node 22 is documented (`site/src/content/docs/install.md:13`, `mcp/package.json:12`) but no script compares `node -v` with it. No minimum Xcode or Swift version is documented or checked; CI only prints `swift --version` and `xcodebuild -version`.
- Build and packaging add swift, xcodebuild, xcrun (`simctl`), lipo, otool, git, ruby, brew, node, npm and npx, and the Windows CI job adds a Windows Swift toolchain and dotnet. Most are implied by "Needs Xcode" or by the Homebrew install line, not named in a requirements list.

## Binaries

| Binary | Called at (file:line) | Checked at (file:line) | README documentation |
|---|---|---|---|
| ffmpeg | `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:116` (extract) and `:183` (seek); arguments at `:117` | Runtime lookup `Sources/CheapshotCore/Video/FFmpegFrameSource.swift:82-91`; refusal at `:100-101`; test skip `Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:20` | `README.md:41` ("`--video` needs ffmpeg on your PATH"); also `site/src/content/docs/install.md:12`, `site/src/content/docs/video.md:8`, `site/src/content/docs/mcp.md:175` |
| docling | `scripts/docling-save:74` (`"$DOCLING" convert ...`) | Resolution `scripts/docling-save:30-31`; executable check `:57`; fake-only test `scripts/check-docling-save.sh:15` | `README.md:73`; also `site/src/content/docs/docling.md:11` and `:78` |
| python3 | `scripts/docling-save:40` (fallback) and `:90` (manifest heredoc) | No explicit check; `scripts/check-docling-save.sh:4` and `:33` assume python3 on PATH | Not in `README.md`; `site/src/content/docs/docling.md:16` and `:74-75` describe Docling's Python environment |
| jq | `plugin/hooks/cheapshot-read.sh:234` onward (hook JSON parsing); `plugin/scripts/cheapshot-statusline.sh:32` | `plugin/hooks/cheapshot-read.sh:234`; `plugin/scripts/cheapshot-statusline.sh:30`; `scripts/check-plugin.sh:5`; `packaging/homebrew/cheapshot.rb:8` (`depends_on "jq"`) | `README.md:15` (brew installs it; added by #230); `site/src/content/docs/install.md:15` and `site/src/content/docs/claude-code.md:50-57` |
| exiftool | `scripts/check-mask.sh:156`, `:159`, `:164-166` | `scripts/check-mask.sh:21`; CI installs it at `.github/workflows/ci.yml:157-160` | Not in `README.md` or the docs site; only the comment at `scripts/check-mask.sh:14` |
| brew | `README.md:10` install line; `scripts/check-formula.sh:27` | `scripts/check-formula.sh:27` runs `brew style` only when brew is present; absence is not a failure. CI uses brew to install exiftool at `.github/workflows/ci.yml:160` | `README.md:10`; `site/src/content/docs/install.md:23` |
| node | `scripts/check-mcp.sh:5` calls `node -p`; `mcp/src/index.ts` and `mcp/src/server.ts` run under Node | `scripts/check-mcp.sh:5`; CI setup at `.github/workflows/ci.yml:304-306`; engine metadata `mcp/package.json:12` (`>=22`) | `README.md:89` implies it through `npx`; `site/src/content/docs/install.md:13` says Node 22 or later |
| npm | `scripts/check-mcp.sh:7`; `scripts/check-site.sh:8`; `.github/workflows/npm-publish.yml:47` | No version check; CI setup-node installs npm with Node at `.github/workflows/ci.yml:304-306` | Not in `README.md`; `site/src/content/docs/install.md:13` covers Node, not npm |
| npx | `plugin/.mcp.json:4`; `README.md:89`; `mcp/README.md:16` | `scripts/check-plugin.sh:53` asserts only that the manifest command string is `npx`, not that npx runs | `README.md:89`; `site/src/content/docs/install.md:13`; `mcp/README.md:16` |
| xcodebuild | `scripts/check-ios-core.sh:69` and later build/test calls; `.github/workflows/ios-core.yml:43`, `:47` | `.github/workflows/ios-core.yml:43` runs `xcodebuild -version`; no `command -v` guard in `scripts/check-ios-core.sh` | `README.md:41` ("Needs Xcode"); `site/src/content/docs/install.md:18` and `:56` |
| swift | `Makefile:3` (`swift build`); `.github/workflows/ci.yml:56` | `.github/workflows/ci.yml:56` runs `swift --version`; no version floor comparison | `README.md:37` (the `make` build; Xcode at `:41`); `site/src/content/docs/install.md:52` |
| lipo | `Makefile:35` | `Makefile:35` fails if lipo is missing, with no install hint | Not in `README.md` |
| otool | `Makefile:36` | `Makefile:36` fails if otool is missing, with no install hint | Not in `README.md` |
| git | `Makefile:19` (`git rev-parse` for the build stamp) | No check; a missing git degrades the stamp to `unknown` rather than failing | Not in `README.md` |
| ruby | `scripts/check-formula.sh:5` (`ruby -c`) | No `command -v` guard; a missing ruby fails at the call with the script's misleading "formula does not parse" | Not in `README.md` |
| xcrun (`simctl`) | `scripts/check-ios-core.sh:80`, `:95` (pick an iOS runtime and simulator) | No `command -v` guard; an empty runtime list is handled by the script; CI gets it from Xcode on the runner (`.github/workflows/ios-core.yml:43`) | `README.md:41` ("Needs Xcode") covers it only implicitly |
| dotnet | `ci/windows/ocr-probe/Program.cs:4` (`dotnet run`); Windows CI job | Installed by `actions/setup-dotnet` at `.github/workflows/ci.yml:232-235`; no local check | Not in `README.md`; CI-only, non-gating Windows probe |
| cheapshot | `plugin/hooks/cheapshot-read.sh:941-944` (the read); `plugin/hooks/cheapshot-warm.sh:90`; `plugin/scripts/cheapshot-statusline.sh:31`; `mcp/src/run.ts:123` (name) and `:145` (spawn); `scripts/docling-save:83` (optional page text) | `plugin/hooks/cheapshot-read.sh:772` (and `:618` for the passthrough note); `plugin/hooks/cheapshot-warm.sh:56`; `plugin/scripts/cheapshot-statusline.sh:29`; `mcp/src/run.ts:179-181` (missing-binary error); `scripts/docling-save:82` | `README.md:10`, `:15` ("The plugin does not bundle it; brew it first") and `:35`; `mcp/README.md:7-11`; `site/src/content/docs/install.md:23` |
| readlink | `plugin/hooks/cheapshot-read.sh:216`, `:331`, `:364`; `scripts/docling-save:35` | `plugin/hooks/cheapshot-read.sh:215` checks `command -v readlink`; `scripts/docling-save:35` does not | Not in `README.md` |
| shasum / sha256sum | `scripts/docling-save:86` | No check; one of the two must exist or the manifest step fails under `set -e` | Not in `README.md` |
| Google Chrome | `scripts/check-mask.sh:44` (headless screenshot) | `scripts/check-mask.sh:18-20` checks the app path | Not in `README.md`; only the comment at `scripts/check-mask.sh:14` |
| uv | Not called by a script; the documented install route for Docling | No check | Not in `README.md`; `site/src/content/docs/docling.md:78` (`uv tool install docling --with onnxruntime`) |

## Unchecked or undocumented

### Called but never checked for presence

- `python3` in `scripts/docling-save:40` is assumed, not probed. If it is missing, the Docling conversion at `:74` has already run and the heredoc at `:90` fails under `set -e`, so the temp folder is cleaned up with no manifest and a shell-level error.
- `shasum` and `sha256sum` at `scripts/docling-save:86` are assumed. The line falls back from one to the other, but neither is probed, so a machine with neither fails after Docling has run.
- `ruby` at `scripts/check-formula.sh:5` is assumed. A missing ruby prints the shell's "command not found" and then the script's own "formula does not parse", which points at the wrong cause.
- `readlink` at `scripts/docling-save:35` is assumed. The plugin hook checks for it (`plugin/hooks/cheapshot-read.sh:215`), but the Docling script does not.
- `uv` is only a docs recommendation (`site/src/content/docs/docling.md:78`). No script calls it or checks for it.
- `git` at `Makefile:19` is optional by design: the fallback writes `unknown` into the build stamp. That is a deliberate degradation, not a check.

### Checked but undocumented

- `exiftool`: `scripts/check-mask.sh:21` refuses to run without it and CI installs it (`.github/workflows/ci.yml:157-160`), but neither `README.md` nor the docs site names it. Only the script comment at `scripts/check-mask.sh:14` lists it.
- `Google Chrome`: `scripts/check-mask.sh:18-20` requires the app at `/Applications/Google Chrome.app`, and the CI comment at `.github/workflows/ci.yml:144-147` explains why the job stays on `macos-latest`. No README or docs page names Chrome as a test dependency.
- `jq` is checked in the hook (`plugin/hooks/cheapshot-read.sh:234`), the status line (`plugin/scripts/cheapshot-statusline.sh:30`), `scripts/check-plugin.sh:5` and the formula (`packaging/homebrew/cheapshot.rb:8`). Until #230 `README.md` never mentioned it; it now names jq only as something brew installs (`README.md:15`), so a from-source user (`README.md:36-38`) is not told the hook needs it. The docs site covers it (`site/src/content/docs/install.md:15`, `site/src/content/docs/claude-code.md:50-57`).

### Documented but not checked

- `ffmpeg` is documented at `README.md:41` and found at runtime (`Sources/CheapshotCore/Video/FFmpegFrameSource.swift:82-91`), but no workflow installs it. `FFmpegFrameSourceTests` skips its real-frame cases when it is absent (`Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:20`), so CI can be green with the video path unexercised.
- `docling` is documented at `README.md:73` and checked at runtime (`scripts/docling-save:30-31`, `:57`), but `scripts/check-docling-save.sh` uses a fake binary (`:15`). The real Docling conversion is never run in CI.
- `brew` is documented at `README.md:10`, but `scripts/check-formula.sh:27` treats its absence as a reason to skip `brew style`, not a failure.
- `npx` is documented at `README.md:89` and `mcp/README.md:16`. `scripts/check-plugin.sh:53` only asserts that the manifest string is `npx`; it does not execute npx.
- `xcodebuild` and `swift` are documented only as "Needs Xcode" (`README.md:41`, `site/src/content/docs/install.md:18`). CI runs `swift --version` and `xcodebuild -version` (`.github/workflows/ci.yml:56`, `.github/workflows/ios-core.yml:43`) but never compares either with a minimum Xcode or Swift version. The macOS 13 deployment floor itself is enforced on the binary by `Makefile:36-38`.

### Version floors and packaging gaps

- Node 22 is documented at `site/src/content/docs/install.md:13` and recorded in `mcp/package.json:12`, but no script checks the running node version. CI's `setup-node` pins 22, so CI alone does not prove a user's node meets the floor.
- The Homebrew formula depends on `jq` and macOS Ventura (`packaging/homebrew/cheapshot.rb:8-9`) but not on ffmpeg. A brew user who runs `--video` still needs a separate `brew install ffmpeg`, which only the docs site and README mention.
- Docling 2 and the `rapidocr`/`onnxruntime` pairing are documented at `site/src/content/docs/docling.md:74-79`, but `scripts/docling-save:74` passes `--ocr-engine rapidocr` without checking that the engine is installed. The script only checks that the docling executable exists (`:57`).

## Follow-ups

1. Partly done by #230: `README.md:15` now says brew installs jq. A from-source user still is not told the plugin hook needs it; one clause beside the Xcode and ffmpeg notes at `README.md:41`, reusing `site/src/content/docs/install.md:15`, would close it.
2. Add exiftool and Google Chrome to the README or a contributor note. Both are required by `scripts/check-mask.sh` (`:20-21`) and CI installs or relies on them, but a contributor reading the README cannot discover that.
3. Probe `python3`, `shasum`/`sha256sum` and `readlink` in `scripts/docling-save` before the Docling run, with one clear error each. Today a missing tool fails after the expensive conversion, under `set -e`.
4. Add a `command -v ruby` guard to `scripts/check-formula.sh` before `ruby -c`, so a missing ruby produces a clear message rather than the misleading "formula does not parse".
5. Install ffmpeg in one CI job and run at least one real-frame `FFmpegFrameSourceTests` case, or add a small `scripts/check-ffmpeg.sh` that fails when ffmpeg is absent. The current skip at `Tests/CheapshotCoreTests/FFmpegFrameSourceTests.swift:20` means CI cannot tell "no ffmpeg" from "video path works".
6. Decide whether the Homebrew formula should add `depends_on "ffmpeg"` or keep it optional and document the extra install in `README.md:41`. The formula currently pulls jq but not ffmpeg.
7. Add a node version check to `scripts/check-mcp.sh` or `scripts/check-plugin.sh` that compares `node -v` with the `>=22` engine in `mcp/package.json:12`, so a local run fails with a version message instead of a syntax or API error.
8. Document the build toolchain binaries (swift, xcodebuild, xcrun, lipo, otool, git, ruby) in the "Build from source" section, or state that Xcode command line tools supply them. Today only Xcode is named.
