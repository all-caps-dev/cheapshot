# Scripts inventory

Read-only inventory of `scripts/` (CHE-574), built at `6f0ac742` and checked in review against the
current tree origin/main `e5a2ec19` (`scripts/`, the workflows and the Makefile are unchanged
between the two except three floor numbers in `scripts/test-floors/redaction/`). Each row names the guard the script
implements and the place CI or the Makefile invokes it, cited by `file:line`. The Makefile
(`Makefile:1-50`) calls no script: its targets are `build`, `check`, `test`, `install` and `clean`,
and every script below is reached through a GitHub workflow, either directly or through another
script. `scripts/test-floors/` is data, not scripts: one file per test suite holding its floor,
read by `scripts/lib-test-floors.sh`.

## Summary

- 32 files at the top level of `scripts/`: 29 `.sh` files (28 scripts plus the sourced helper
  `lib-test-floors.sh`), the extensionless shell tool `docling-save`, and 2 Swift scripts
  (`mask-sample.swift`, `make-warm-up-png.swift`).
- 29 are reached by CI, directly or through another script. Three are not: `check-phase2.sh`,
  `check-phase3.sh` and `make-warm-up-png.swift`.
- The largest guard by line count is `check-workflows.sh` (426 lines). It parses every workflow
  and asserts the job graph, gates, time limits, skip lists, floor wiring and Windows pins, then
  runs four of the `test-*` scripts against the real workflow files.
- Redaction safety is guarded in layers: `check-redaction-tests.sh` and
  `check-redact-portable-tests.sh` run the suites and enforce per-suite floors plus named-test
  proof, while `check-workflows.sh` proves those scripts gate the right jobs.
- Most scripts write only to temp folders they remove, and `render-formula.sh` prints to stdout.
  The ones that write inside the checkout: `docling-save` (its `--dest` package, default
  `./docling-save`), `check-mcp.sh` (`npm ci` and the build in `mcp/`, `check-mcp.sh:191-192`),
  `check-site.sh` (`npm ci` and the build in `site/`, `check-site.sh:8-9`), `check-phase2.sh`
  (`make build`, `check-phase2.sh:11`), and `test-check-test-floors.sh`, which writes two
  throwaway floor files into `scripts/test-floors/redaction/` and removes them on exit
  (`test-check-test-floors.sh:10-13`).

## Scripts

| Script | What it checks | Called from |
|---|---|---|
| `check-docling-save.sh` | Runs `scripts/docling-save` with a fake `docling`: usage and error codes, package layout, relative picture links, manifest fields, no overwrite without `--force`. | `ci.yml:287` (`checks` job). |
| `check-formula.sh` | Parses `packaging/homebrew/cheapshot.rb`, asserts MIT license, Ventura floor, release URL shape, `jq` dependency, `--version` test block; renders the tap formula and checks that only url and sha256 change. | `ci.yml:75` (`test-core`). |
| `check-golden-numbers.sh` | Rebuilds the golden case list a merge into a base ref would produce and fails when one number names two files, while leaving clashes already on the base as notes. | `ci.yml:298` (`checks`, against `origin/main`). |
| `check-ios-core.sh` | Builds CheapshotCore for iOS device and Simulator, picks an iOS 17+ iPhone Simulator, runs the tests, enforces a 1166-test floor and requires `GoldenTests.testGoldenCases` to pass; `--skip` and `--suite` split slow suites out. | `ios-core.yml:47` (main run), `ios-core.yml:57`, `ios-core.yml:67`, `ios-core.yml:77` (`--suite` jobs). |
| `check-license.sh` | Asserts `LICENSE` is MIT, no tracked file outside the frozen spec still says BUSL or Business Source, and the old license images are gone. | `ci.yml:279` (`checks`). |
| `check-mask.sh` | End-to-end mask proof: renders a fake settings page in headless Chrome, masks it, samples pixels to prove secret lines are black and normal lines unchanged, exercises the plugin Read hook, checks the too-tall refusal path, and strips JPEG GPS, camera, date, IPTC and XMP metadata. | `ci.yml:162` (`test-mask-e2e`). |
| `check-mcp.sh` | Builds and tests the MCP package, checks the package name and bin path, the shebang, and that `npm pack` ships the required files and omits tests and sources. | `ci.yml:312` (`plugin-and-mcp`), `npm-publish.yml:42`. |
| `check-no-canimport-appkit.sh` | Fails if any Swift source, test or `Package.swift` uses `canImport(AppKit)`; fails closed on grep errors. | `ci.yml:283` (`checks`), also `check-ios-core.sh:55`. |
| `check-phase2.sh` | Legacy phase 2 acceptance sweep: license, workflows, formula, README, site, full `swift test`, `make build check`, and the release runbook tag step. | Not called by any workflow or the Makefile. |
| `check-phase3.sh` | Legacy phase 3 acceptance sweep: plugin, MCP, README, workflows, site, fake-binary parity, full `swift test`, `allow` usage line, and the phase 3 runbook. | Not called by any workflow or the Makefile. |
| `check-plugin.sh` | Validates plugin and marketplace manifests, hook matcher, `CLAUDE_PLUGIN_ROOT` path, fake-binary parity, hook and warm-up tests, SKILL.md frontmatter and content, and the pinned MCP version. | `ci.yml:310` (`plugin-and-mcp`). |
| `check-readme.sh` | Caps README at 100 lines and asserts the docs link, required sections, brew line, exit-code line, alt text, injection note and plugin install line. | `ci.yml:285` (`checks`). |
| `check-redact-portable-tests.sh` | Runs the redact engine's portable suites, enforces each suite's floor from `scripts/test-floors/redact-portable/`, requires `testNoWritableOutcomeWithoutAllThreeGates` to pass, and can read a saved log with `--log` instead of running tests. | `ci.yml:68` (`test-core`, `--log`), `ci.yml:224` (`windows-core`). |
| `check-redaction-tests.sh` | Runs the redaction and ledger suites, enforces each suite's floor from `scripts/test-floors/redaction/`, and requires `GoldenTests.testGoldenCases` to pass. | `ci.yml:216` (`windows-core`). |
| `check-site.sh` | Builds the Astro docs site, checks routes, `.nojekyll`, skip link, alt text, research and credits page parity, and reads theme colours from the built CSS to enforce AA contrast against the recorded baseline. | `pages.yml:26`. |
| `check-windows-pins.sh` | Parses `windows-core` from YAML and fails unless every `uses:` is a 40-character SHA with a matching `# vX.Y.Z` comment in the raw file. | `check-workflows.sh:421`, reached from `ci.yml:281`. |
| `check-workflows.sh` | Parses every workflow and asserts the CI plan: docs-only gate, test-core and slow-job wiring, floors and skip lists, mask job, aggregate test gate, Windows ledger coverage and pins, iOS triggers and splits; then runs four self-tests. | `ci.yml:281` (`checks`). |
| `ci-changes.sh` | Classifies changed paths from stdin and prints `code=false` only for documentation, failing open on no input. | `ci.yml:36` (`changes` job). |
| `ci-test-gate.sh` | Reads `NEEDS` and passes only when every macOS test job succeeded, or skipped on a docs-only PR; malformed input fails closed. | `ci.yml:179` (`test` job). |
| `contrast-ratio.sh` | Computes WCAG contrast for hex or oklch colour pairs and exits nonzero below AA 4.5:1. | `check-site.sh:43-44`, `check-site.sh:52`, `check-site.sh:65`, reached from `pages.yml:26`. |
| `docling-save` | User tool: converts one PDF with Docling into a self-contained folder (PDF, markdown, JSON, images, optional cheapshot OCR text, manifest), never overwriting without `--force`. | Exercised by `check-docling-save.sh:7-9`, `check-docling-save.sh:33`, `check-docling-save.sh:51`, `check-docling-save.sh:53`, reached from `ci.yml:287`. |
| `lib-test-floors.sh` | Shared floor reader: validates floor file names and values, resolves a suite's floor, builds the `swift test --filter` regex, and counts executed tests less skipped tests. | Sourced by `check-redaction-tests.sh:15`, `check-redact-portable-tests.sh:29`, `run-slow-suite.sh:15`, `check-ios-core.sh:51`. |
| `make-warm-up-png.swift` | Draws `plugin/hooks/warm-up.png`, the small image the warm-up hook reads. | Not called by any workflow or the Makefile; run by hand. |
| `mask-sample.swift` | Numeric pixel helper: prints the fraction of opaque-black pixels or the count of changed pixels in a box, and fails on size mismatch. | `check-mask.sh:122`, reached from `ci.yml:162`. |
| `render-formula.sh` | Prints the tap formula from `packaging/homebrew/cheapshot.rb` with only url and sha256 replaced; rejects bad tags and sha256 values. | `release.yml:142`, also exercised by `check-formula.sh:14`, `check-formula.sh:19`, `check-formula.sh:20`. |
| `run-slow-suite.sh` | Runs one slow suite with a floor, defaulting to `scripts/test-floors/slow/<Suite>`, and fails unless enough tests ran and `swift test` exited zero. | `ci.yml:114`, `ci.yml:126`, `ci.yml:140`, `ci.yml:272`. |
| `test-check-golden-numbers.sh` | Builds throwaway git repos and tests `check-golden-numbers.sh`: free number, clash, rename, cherry-pick, renumber, missing base ref, three-digit clash, non-ASCII names, colour config, subfolders, and clashes already on main. | `ci.yml:292` (`checks`). |
| `test-check-ios-core.sh` | Tests `check-ios-core.sh` with fake `xcodebuild`, `xcrun` and `grep`: simulator choice, floors, golden line, skip enforcement, suite mode, floor files, and fail-closed AppKit guard. | `ios-core.yml:45`. |
| `test-check-test-floors.sh` | Tests the floors scripts against a stub swift: per-suite floors, warnings, missing suites, skipped tests, log mode, malformed floor files, and slow-suite floor resolution. | `check-workflows.sh:425`, reached from `ci.yml:281`. |
| `test-check-windows-pins.sh` | Tests `check-windows-pins.sh`: pinned refs pass; unpinned, short, untagged, oddly formatted or missing steps fail. | `check-workflows.sh:422`, reached from `ci.yml:281`. |
| `test-ci-changes.sh` | Tests `ci-changes.sh`: docs-only paths skip, code and test-read docs run, and empty input fails open. | `check-workflows.sh:423`, reached from `ci.yml:281`. |
| `test-ci-test-gate.sh` | Tests `ci-test-gate.sh`: pass only when every job passed or skipped on a docs-only PR, and malformed `NEEDS` fails closed. | `check-workflows.sh:424`, reached from `ci.yml:281`. |

## Scripts that CI does not call

- `check-phase2.sh`: a full acceptance sweep from the phase 2 release. It runs `swift test` with no
  filter, `make build check`, and five other check scripts. CI now runs those checks in separate
  jobs, so this script is manual-only and duplicates work. It is not referenced by any workflow,
  the Makefile, or another script.
- `check-phase3.sh`: the phase 3 acceptance sweep. It repeats plugin, MCP, README, workflows and
  site checks, adds fake-binary parity and the `allow` usage line, and runs `swift test` with no
  filter. It is manual-only for the same reason as phase 2.
- `make-warm-up-png.swift`: a one-off generator for `plugin/hooks/warm-up.png`. Its own header says
  to run it by hand. No workflow or Makefile target invokes it. CI does pin the shipped image:
  `check-plugin.sh:41` asserts the PNG exists, and
  `Tests/CheapshotCoreTests/WarmUpTests.swift:54-59` requires its bytes to equal the copy
  embedded in `Sources/CheapshotCore/OCR/WarmUp.swift`. What CI never checks is that the
  generator still produces those bytes.

`docling-save`, `render-formula.sh`, `mask-sample.swift`, `contrast-ratio.sh` and
`lib-test-floors.sh` are not invoked by name in a workflow either, but CI does exercise each of
them through the calling script listed in the table above.

## Follow-ups

- The Makefile has no script calls at all. `make check` only inspects the built binary (universal
  slices, minos, stamp), and `make test` runs the unfiltered Swift suite. Every shell-level guard
  depends on GitHub Actions or a manual run, so a local `make test` can be green while a workflow
  guard would fail.
- `check-phase2.sh` and `check-phase3.sh` are dead weight for CI. Either wire one of them into a
  scheduled job as a belt-and-braces sweep, or retire them and keep the individual checks they
  duplicate. Their unfiltered `swift test` is the slowest thing they do. The release runbooks
  still name them as steps (`docs/release.md:43`, `docs/release-phase3.md:6`), so retiring them
  means editing those runbooks in the same change.
- `make-warm-up-png.swift` has no guard that it still reproduces `plugin/hooks/warm-up.png`.
  Low stakes: the shipped PNG is the artifact, and `WarmUpTests.swift:54-59` already fails
  `swift test` if a regenerated PNG is not also copied into `WarmUp.swift`. The gap matters only
  when someone reruns the generator on a macOS whose Menlo renders differently; optional.
- `docling-save` is tested only against a fake `docling`. The real converter, its OCR engine and
  its version-dependent JSON are never exercised in CI, so a Docling upgrade can break the package
  without any check noticing.
- `check-mask.sh` needs Chrome, `jq`, `swift` and `exiftool`, and runs only on `macos-latest`. It
  cannot run on the self-hosted mini runners because headless Chrome needs a GUI session
  (`ci.yml:144-145`), so the mask end-to-end proof is unavailable on the mini lane.
- `check-workflows.sh` is the single largest guard and asserts CI structure by parsing YAML with
  Ruby. It is also the only place that runs four `test-*` scripts, so a change to those tests is
  gated only when the workflow check runs, not by `make test`.
