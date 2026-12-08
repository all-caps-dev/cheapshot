# Release history digest: v0.5.0 to v0.6.6

Read-only digest built from `git tag` and `git log <tagA>..<tagB> --oneline`. Line citations are checked against main at `e5a2ec19` (after #229, #230 and #231). Tags in the window: v0.5.0 (`bff1aa24`), v0.6.0 (`1c0876ab`), v0.6.5 (`f8f29280`), v0.6.6 (`16a59977`). The earlier v0.5.0-alpha (2026-09-13) and v0.5.0-rc1 (2026-10-29) tags sit before v0.5.0 and are outside the requested window (`docs/release.md:5`, `docs/release.md:9`).

## Summary

- Window volume: 82 commits across three tag pairs, 10 for v0.5.0..v0.6.0, 50 for v0.6.0..v0.6.5 and 22 for v0.6.5..v0.6.6. The CHANGELOG's UTC dates match the tag commits' UTC dates for 0.6.0 (2026-11-26), 0.6.5 (2026-11-29) and 0.6.6 (2026-11-30). 0.5.0 is the exception: v0.5.0 is an annotated tag whose tag object is dated 2026-11-04 00:29 UTC, but the commit it points at (`bff1aa24`) is dated 2026-11-03 21:47 UTC, so the CHANGELOG's 2026-11-04 is the tag date, not the commit date (`CHANGELOG.md:275`, `CHANGELOG.md:247`, `CHANGELOG.md:179`, `CHANGELOG.md:147`; `docs/release.md:5`, `docs/release.md:14`, `docs/release.md:19`).
- v0.5.0 shipped the first public release: a universal binary signed with Developer ID, notarized, and a Homebrew tap (`CHANGELOG.md:277`, `docs/release.md:9`).
- v0.6.0 was the security and rule-set release: flag injection fixed, raw output gated behind a person, strict hook mode, 24 new redaction rules, a masked-pixel copy for agents and metadata stripping from every copy an agent sees (`CHANGELOG.md:251`, `CHANGELOG.md:253`, `CHANGELOG.md:261`, commits `6d4d7e7b`, `32405ef1`, `e3ac2339`, `7c5f2c99`). The 0.6.0 CHANGELOG section lists only the security and rule work; the mask copy and the metadata strip appear only in the commits (see Follow-ups).
- v0.6.5 was the largest range and added rules file v2 with presets and switches, `--clipboard` and `--clipboard-out`, an OCR time limit, and a hook that fails closed on OCR failure or blank reads (`CHANGELOG.md:181`, `CHANGELOG.md:199`, `CHANGELOG.md:208`, `CHANGELOG.md:224`, commits `72fa67b6`, `2dd9ced5`, `08bc6f29`, `7a4ad226`).
- v0.6.6 closed Cookie and mask paint gaps, added the ledger session tag, and declared the project a beta in the README and CHANGELOG (`CHANGELOG.md:149`, `CHANGELOG.md:153`, `CHANGELOG.md:161`, `CHANGELOG.md:166`, `README.md:5`, commits `ce8487d4`, `0e0935b0`, `9eb7e82d`, `16a59977`).
- Version state at main `e5a2ec19`: binary base version 0.6.6, plugin 0.1.5, cheapshot-mcp 0.1.4 (`Sources/CheapshotCore/Version.swift:8`, `plugin/.claude-plugin/plugin.json:4`, `mcp/package.json:3`).

## Tag ranges

### v0.5.0..v0.6.0 (10 commits, tag dates 2026-11-04 and 2026-11-26 UTC; the v0.5.0 commit itself is dated 2026-11-03 UTC)

- `24c3891a` marked the release runbook as shipped for v0.5.0, and that record still opens the runbook (`docs/release.md:5`).
- `79b86128` added CI publishing of cheapshot-mcp to npm with provenance, so the MCP package is published from a tagged workflow rather than a laptop (`mcp/package.json:3`, `.github/workflows/npm-publish.yml:1`).
- `e7fa73d6` led the home and introduction pages with the idea that any LLM can read images as text, which is the product positioning the site still opens with (`site/src/content/docs/introduction.mdx:3`).
- `7be973a2` added self-hosted Plausible analytics to the docs, with no cookies (`site/astro.config.mjs:19`).
- `6d4d7e7b` fixed flag injection: a path such as `--raw` can no longer act as a flag, and the MCP server refuses any path, `newest.dir` or video path that starts with `-` (`mcp/src/args.ts:92`, `CHANGELOG.md:253`).
- `32405ef1` shipped cheapshot-mcp 0.1.3 with three policy changes: `raw: true` needs a person (`CHEAPSHOT_ALLOW_RAW=1`), a strict hook mode denies on every failure, and the rule set grew by 24 rules (`mcp/src/args.ts:28`, `plugin/hooks/cheapshot-read.sh:95`, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift:54`, `CHANGELOG.md:254`, `CHANGELOG.md:256`, `CHANGELOG.md:261`).
- `e4f1a0a2` added the Claude PR review and second review workflows (`.github/workflows/claude-review.yml:1`; not in the CHANGELOG).
- `e3ac2339` added `cheapshot mask`, a copy with opaque black boxes over every line whose text a rule changed or that Vision read under the confidence floor (`Sources/CheapshotCore/Mask/Masker.swift:1`, `Sources/CheapshotCore/Mask/Masker.swift:15`).
- `7c5f2c99` stripped location and device metadata from every copy an agent sees: `cheapshot allow` and `cheapshot mask` hand over pixels redrawn into a fresh canvas, so no metadata comes along (`Sources/CheapshotCore/Mask/Masker.swift:55`, `Sources/CheapshotCLI/Runner.swift:340`, `Tests/CheapshotCLITests/StripMetadataTests.swift:1`). The allowlist metadata checkers came later: the JPEG and PNG ones in 0.6.5 (`b999bd69`, `b2ff2fef`) and `ImageMetadata.swift` after 0.6.6 (`973bc57e`, CHE-66). Not in the CHANGELOG.
- `1c0876ab` released v0.6.0 (`CHANGELOG.md:247`, `docs/release.md:14`).

### v0.6.0..v0.6.5 (50 commits, tags dated 2026-11-26 and 2026-11-29 UTC)

- `7a4ad226` made the Read hook fail closed on images in default mode too: a failed OCR run, a missing `jq`, or an empty screenshot after the retry denies the Read (`plugin/hooks/cheapshot-read.sh:247`, `CHANGELOG.md:188`).
- `96196b22` made the hook decide PDF from the binary's result and the `.pdf` name together, not the extension alone (`CHANGELOG.md:190`).
- `c55b48ea` made masked copies mode 0600, refused an unsafe default folder and swept old copies; the private folder is created and checked as 0700 and the copy as 0600 (`Sources/CheapshotCLI/Runner.swift:405`, `Sources/CheapshotCLI/Runner.swift:427`, `CHANGELOG.md:191`).
- `23d35359` made `cheapshot mask` refuse to write or allow a copy when a screenshot-like image reads blank, with the cold-start retry included (`CHANGELOG.md:192`, `Sources/CheapshotCore/Mask/Masker.swift:39`).
- `24838e2d` made the hook name `cheapshot mask` only on a 0.6.1+ binary, reading the `version` field of the `--json` run it already makes (`plugin/hooks/cheapshot-read.sh:813`, `plugin/hooks/cheapshot-read.sh:829`, `CHANGELOG.md:193`).
- `856295b3` marked the 0.6.0 heading as released (2026-11-26, from the v0.6.0 tag) in an overnight build on GLM-5.3-Flash-1104, per its subject (`CHANGELOG.md:235`, `CHANGELOG.md:247`).
- `5d832ad5` moved the read pipeline into CheapshotCore and added an iOS build of the core (`Sources/CheapshotCore/Pipeline/Pipeline.swift:103`, `CHANGELOG.md:229`).
- `6d116085` split CheapshotPortable and added a windows-latest core job (`CHANGELOG.md:229`, `CHANGELOG.md:240`).
- `02d7c9d6` prepared the release as 0.6.1; it shipped as 0.6.5 and there is no v0.6.1 tag (`CHANGELOG.md:183`, `docs/release.md:21`).
- `310f634c`, `cfebb89d` and `2dd9ced5` added the clipboard seam, `cheapshot --clipboard` and `--clipboard-out`, including the rule that clipboard text is never read and the clipboard is never written without `--clipboard-out` (`Sources/CheapshotCLI/Options.swift:283`, `Sources/CheapshotCore/Clipboard/Clipboard.swift:61`, `CHANGELOG.md:210`, `CHANGELOG.md:211`).
- `72fa67b6`, `7c82e3c2`, `4410ee49` and `54e90296` built rules file v2: an object form with presets and disabled rules, a rule catalog with groups, `--preset`, `--all-rules` and `--list-rules` (`Sources/CheapshotPortable/Redaction/RuleFile.swift:5`, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift:1`, `Sources/CheapshotPortable/Redaction/RuleSelection.swift:9`, `CHANGELOG.md:201`, `CHANGELOG.md:202`).
- `d8e13995` made agents always get every rule: the hook and MCP pass `--all-rules`, and `mask` always runs every built-in rule (`plugin/hooks/cheapshot-read.sh:916`, `mcp/src/args.ts:108`, `CHANGELOG.md:205`).
- `ffe76b5f` fixed the empty first Cookie pair, `935dbd4a` fixed the lowercase-word `sk-` key, and `69ee9047` let a multi-line custom rule match across a code-fence line (`Sources/CheapshotPortable/Redaction/CookieChain.swift:3`, `Sources/CheapshotPortable/Redaction/Redactor.swift:285`, `CHANGELOG.md:215`, `CHANGELOG.md:217`, `CHANGELOG.md:219`).
- `08bc6f29` put a 100 s read budget and a 50 s per-request deadline around Vision, so a hung read fails instead of outlasting the hook (`Sources/CheapshotCore/OCR/VisionGate.swift:1`, `CHANGELOG.md:224`). After 0.6.6, `c3445821` (#109, CHE-201) cut the binary's budget and deadline to 25 s and the hook's to 30 s, and #231 let `CHEAPSHOT_READ_BUDGET` raise a CLI or MCP read back up to 100 s, never a hook read (`Sources/CheapshotCore/OCR/OCR.swift:53`, `Sources/CheapshotCore/OCR/OCR.swift:61`, `plugin/hooks/cheapshot-read.sh:59`, `plugin/hooks/cheapshot-read.sh:63`, `CHANGELOG.md:57`, `CHANGELOG.md:134`).
- `f9899dbd` made a timed-out read ask the user instead of passing the file raw, because Claude Code kills a hook at 120 s and then runs the Read as if the hook said nothing (`plugin/hooks/cheapshot-read.sh:51`, `CHANGELOG.md:195`).
- `f6e97362` made mask paint every line of a hit that spans several OCR lines, and `b4a76878` made it paint a hit that crosses the fence lines the text output adds (`Sources/CheapshotCore/Mask/Masker.swift:118`, `Sources/CheapshotCore/Mask/Masker.swift:108`, `CHANGELOG.md:196`, `CHANGELOG.md:197`).
- `d9ac040d` added the linear Cookie scanner after the chained regex, with hits added only after every other rule so it never hides less than main (`Sources/CheapshotPortable/Redaction/CookieChain.swift:7`, `CHANGELOG.md:216`).
- `b999bd69`, `b2ff2fef`, `a69179ed`, `73e69289`, `3b9f866b`, `505f85d4`, `a7fd2846` and `8faf733f` landed internal groundwork for a future `cheapshot redact`: JPEG and PNG metadata scrubbers, the write-or-refuse decision table and blank check, output naming, a no-clobber publish step, an argument parser, `PDFSource.renderCropBox` and `PDFLayerBoxes` (`CHANGELOG.md:231`, `Sources/CheapshotCore/Redact/Publish.swift:6`, `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:65`).
- `5136496b` gated the redact portable tests on macOS with per-suite floors and capped the test job at 30 minutes, and `b109bd2a` and `56fb1687` added gated measurements for TOKEN scaling and loader decode across EXIF orientations (`CHANGELOG.md:243`, `CHANGELOG.md:244`, `docs/measurements/token-rule-scaling-2026-11.md:1`, `docs/measurements/loader-diff-2026-11.md:1`).
- `ec87c127` documented 0.6.5 on the site, including clipboard, rules v2 and the redaction fixes (`site/src/content/docs/use.md:17`, `site/src/content/docs/redaction.md:145`, `CHANGELOG.md:235`).
- `f8f29280` dated and released 0.6.5 (`CHANGELOG.md:179`, `docs/release.md:23`).

### v0.6.5..v0.6.6 (22 commits, tags dated 2026-11-29 and 2026-11-30 UTC)

- `ce8487d4` redacted Cookie values after `sid=" ` and `sid=""`, `cce23a9f` fixed a Cookie cue inside an accepted quoted head, `85b3121a` added loose Cookie pairs and comma runs, and `2b15cbe5` added Cookie values in curl flags, call arguments and after a quote and a gap (`Sources/CheapshotPortable/Redaction/CookieChain.swift:102`, `CHANGELOG.md:155`, `CHANGELOG.md:158`).
- `0e0935b0` made a fence hit also paint the nearest at-or-above-floor line, and `5ac96dcb` made a re-read round read the floor page before it ends (`Sources/CheapshotCore/Mask/Masker.swift:108`, `CHANGELOG.md:163`, `CHANGELOG.md:164`).
- `9eb7e82d` added `--session` to tag every ledger line with an opaque caller id and `--ledger --by-session` to group by it, biggest saving first; the hook passes the conversation's `session_id` and falls back when an older binary refuses the flag (`Sources/CheapshotPortable/Ledger/Ledger.swift:23`, `Sources/CheapshotPortable/Ledger/Ledger.swift:138`, `plugin/hooks/cheapshot-read.sh:938`, `CHANGELOG.md:168`).
- `5b5157fa` changed the hook message for an image whose Vision read ran out of time: it still denies in default mode but no longer tells the user to reinstall (`plugin/hooks/cheapshot-read.sh:45`, `CHANGELOG.md:172`).
- `c0888af4` added a JPEG scan verifier that refuses any byte a baseline scan does not need, `b2348f07` removed unchecked `redactLines` from the public API and made `pixelSize` refuse an absurd box, and `d4b363ec` kept a NaN-width box in its reading-order place on Windows (`Sources/CheapshotPortable/Redact/JPEGScanVerifier.swift:1`, `Sources/CheapshotCore/PDF/PDFSource.swift:129`, `Sources/CheapshotPortable/OCR/Layout.swift:121`, `CHANGELOG.md:159`).
- `dcb925ca` shipped cheapshot-mcp 0.1.4 and plugin 0.1.4, and `519f1b5f` prepared 0.6.6 with plugin 0.1.5 (`mcp/package.json:3`, `plugin/.claude-plugin/plugin.json:4`, `CHANGELOG.md:151`, `docs/release.md:25`).
- `519f1b5f` also moved the Homebrew tap to a formula rendered from `packaging/homebrew/cheapshot.rb`, so `depends_on "jq"` reaches the tap with the next tag; the release workflow renders it and excludes prerelease tags (`packaging/homebrew/cheapshot.rb:8`, `scripts/render-formula.sh:3`, `.github/workflows/release.yml:110`, `.github/workflows/release.yml:118`, `CHANGELOG.md:177`).
- `02e594de` made docs-only PRs skip the macOS test job and moved `ios-core` off pull requests, to run after merge and nightly; since CHE-496 it runs once a day and by hand only (`.github/workflows/ci.yml:18`, `scripts/ci-changes.sh:21`, `.github/workflows/ios-core.yml:4`). Not in the CHANGELOG.
- `16a59977` dated 0.6.6 and called it a beta in the README and CHANGELOG (`README.md:5`, `CHANGELOG.md:147`, `CHANGELOG.md:149`).

## Themes

### Security and fail-closed behaviour

- The direction across the window is consistent: every failure moves toward hiding more, never showing more. The hook fails closed on a failed OCR run, a missing `jq`, a blank screenshot after the retry, an ambiguous PDF result and a timed-out read (`plugin/hooks/cheapshot-read.sh:247`, `CHANGELOG.md:188`, `CHANGELOG.md:190`, `CHANGELOG.md:195`). After 0.6.6 the hook also fails closed when jq fails on its own input (`CHANGELOG.md:74`).
- Agent inputs are constrained at the boundary: a path starting with `-` is refused by the MCP server, `raw: true` needs `CHEAPSHOT_ALLOW_RAW=1`, and the hook passes `--all-rules` so a rules file can never thin out what an agent sees (`mcp/src/args.ts:28`, `mcp/src/args.ts:92`, `plugin/hooks/cheapshot-read.sh:916`, `CHANGELOG.md:253`, `CHANGELOG.md:254`, `CHANGELOG.md:205`).
- Masked copies became private files: mode 0600, a 0700 default folder, a refusal on a symlink or wrong owner, and a blank-read refusal so an old binary cannot hand an unmasked original to an agent (`Sources/CheapshotCLI/Runner.swift:405`, `Sources/CheapshotCLI/Runner.swift:414`, `Sources/CheapshotCLI/Runner.swift:427`, `site/src/content/docs/use.md:254`, `CHANGELOG.md:191`, `CHANGELOG.md:192`).

### Redaction widening

- v0.6.0 added 24 provider and credential rules, including ANTHROPIC_KEY, GITLAB_PAT, STRIPE_KEY, IBAN, PGP private key blocks and SECRET for assignment context (`Sources/CheapshotPortable/Redaction/RuleCatalog.swift:54`, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift:55`, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift:57`, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift:78`, `Sources/CheapshotPortable/Redaction/RuleCatalog.swift:82`, `CHANGELOG.md:261`).
- The Cookie rule was the main widening target across 0.6.5 and 0.6.6: malformed segments, empty pairs, loose pairs, comma runs, a cue inside an accepted head, curl flags and quoted call arguments (`Sources/CheapshotPortable/Redaction/CookieChain.swift:3`, `Sources/CheapshotPortable/Redaction/CookieChain.swift:102`, `CHANGELOG.md:215`, `CHANGELOG.md:216`, `CHANGELOG.md:155`, `CHANGELOG.md:157`, `CHANGELOG.md:158`).
- Rules file v2 added presets and switches but kept the failure direction: unknown preset, unknown rule name, unknown top-level key, wrong version or malformed object exits 2, and the default file warns while keeping every built-in rule (`Sources/CheapshotPortable/Redaction/RuleFile.swift:5`, `site/src/content/docs/redaction.md:181`, `CHANGELOG.md:204`).
- The `--json` `lines` array was made to withhold rather than show a line `text` hides: when the redacted lines cannot rebuild `text` exactly, every line's text becomes `[REDACTED]` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:107`, `CHANGELOG.md:220`).

### Mask correctness

- Mask moved from painting only a rule's own span to painting every line of a hit over several OCR lines, then every line around a fence hit, then the nearest at-or-above-floor line, with a re-read round that reads the masked copy's text output before it ends (`Sources/CheapshotCore/Mask/Masker.swift:52`, `Sources/CheapshotCore/Mask/Masker.swift:108`, `Sources/CheapshotCore/Mask/Masker.swift:118`, `CHANGELOG.md:196`, `CHANGELOG.md:163`, `CHANGELOG.md:164`).
- After 0.6.6 (`c8904747`, CHE-133), outside this window, the masker's OCR source also reads banded passes, a superset of main's, so a hit main sees is still painted (`Sources/CheapshotCore/Mask/Masker.swift:78`, `Sources/CheapshotCore/Mask/Masker.swift:80`).
- Mask still refuses to paint on a blank first read and refuses to allow the copy, so a cold start cannot let an unmasked image through (`Sources/CheapshotCore/Mask/Masker.swift:39`, `CHANGELOG.md:192`).

### Portability and CI

- The read pipeline moved into CheapshotCore and platform-neutral code into CheapshotPortable, with AppKit paths guarded by `#if os(macOS)` rather than `canImport(AppKit)` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:103`, `CHANGELOG.md:229`, `CHANGELOG.md:230`).
- CI gained an iOS core job, a Windows core job, Claude PR review workflows and per-suite redact test floors (`CHANGELOG.md:240`, `CHANGELOG.md:243`, `.github/workflows/ci.yml:186`, `.github/workflows/claude-review.yml:1`).
- A later change made docs-only PRs skip the macOS test job, so a documentation change no longer occupies a Mac runner (`.github/workflows/ci.yml:18`, `scripts/ci-changes.sh:21`).

### Release engineering and docs

- The release process is documented as hand steps for the maintainer plus AGENT steps, with binary and MCP release orders kept separate (`docs/release.md:3`, `docs/release.md:27`, `docs/release.md:33`).
- The Homebrew tap now receives the whole rendered formula on every `v*` tag, with `depends_on "jq"`, a refusal to move the tap downward, and no prerelease tags on the stable tap (`packaging/homebrew/cheapshot.rb:8`, `scripts/render-formula.sh:3`, `.github/workflows/release.yml:118`, `.github/workflows/release.yml:119`, `CHANGELOG.md:177`).
- The site documents the shipped feature set page by page: clipboard and rules flags on the use page, rules file v2 on the redaction page, the mask gate and timeout behaviour on the Claude Code page (`site/src/content/docs/use.md:17`, `site/src/content/docs/redaction.md:145`, `site/src/content/docs/claude-code.md:75`).

### Beta posture

- v0.6.6 is explicitly a beta: saving tokens is the main use, redaction is best-effort, an OCR misread can leave a secret unmasked, and the plugin hook and MCP server hand text straight to the agent (`README.md:5`, `CHANGELOG.md:147`, `CHANGELOG.md:149`).

## Follow-ups

- The 0.6.1 version was skipped: the release was prepared as 0.6.1 and shipped as 0.6.5, so any tooling or docs that assume a 0.6.1 tag will not find one (`CHANGELOG.md:183`, `docs/release.md:21`).
- At 0.6.5, redaction still had strict expected failures held open on purpose: a token named in prose with no separator, and the two Cookie side effects listed under Redaction (`CHANGELOG.md:241`). After 0.6.6 a safe subset of the prose case is redacted as SECRET (`CHANGELOG.md:36`).
- The lowercase-word `sk-` key fix accepts one key per key word, so a second key later on the same line is not redacted, and ` - `, `->` and `→` are not accepted as separators (`CHANGELOG.md:218`).
- Mask has a known limit with identical copies of a line around a hit: the copy painted may not be the one the hit took, though what shows is then exactly what the text output shows (`CHANGELOG.md:196`).
- The redact engine groundwork landed in 0.6.5 but nothing calls it: `cheapshot redact` is not a command in that release and `redact` on the command line is still read as a file name (`CHANGELOG.md:231`, `Sources/CheapshotCore/Redact/Publish.swift:6`). After 0.6.6, `cheapshot redact` says it is not built yet and exits 2 (`CHANGELOG.md:89`).
- The read budget changed after 0.6.6 and the next release ships that change (already listed under Unreleased): the shipped 0.6.5 and 0.6.6 binary and hook used 100 s (`git show v0.6.6:plugin/hooks/cheapshot-read.sh`, `budget=100`), and main since `c3445821` (#109, CHE-201) uses 25 s in the binary and 30 s in the hook, with `CHEAPSHOT_READ_BUDGET` raising only CLI and MCP reads up to 100 s (`plugin/hooks/cheapshot-read.sh:37`, `plugin/hooks/cheapshot-read.sh:59`, `Sources/CheapshotCore/OCR/OCR.swift:53`, `CHANGELOG.md:57`, `CHANGELOG.md:134`).
- The 0.6.0 CHANGELOG section does not list three changes that shipped in the v0.6.0 tag range: `cheapshot mask` (`e3ac2339`, #18), the metadata strip (`7c5f2c99`, #19) and the Claude review workflows (`e4f1a0a2`, #17); `02e594de` (docs-only CI skip) is also not in the 0.6.6 section (`CHANGELOG.md:247`, `CHANGELOG.md:147`).
- The site and README still describe 0.6.6 as a beta, so the next release needs a deliberate decision to leave beta, not an automatic version bump (`README.md:5`, `CHANGELOG.md:149`, `Sources/CheapshotCore/Version.swift:8`).
