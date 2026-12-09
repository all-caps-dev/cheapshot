# Windows CI: windows-core, windows-cookie-fuzz and the OCR probe

Read-only analysis of the Windows jobs, written for CHE-757 at origin/main `df614ee7`; line cites are anchored at this branch's base `2fa5326`, where no cited file differs. Files
examined: `.github/workflows/ci.yml:219-310`, `ci/windows/make-ocr-fixture.swift`,
`ci/windows/ocr-probe/Program.cs`, `ci/windows/ocr-probe/OcrProbe.csproj`,
`scripts/check-windows-pins.sh`, plus the floor files and check scripts they call. No source file
changed. Every claim cites a file and line in that tree. Job lists: docs/analysis/ci-inventory.md
(the two job rows at docs/analysis/ci-inventory.md:27-28; its `ci.yml` line numbers are from an
older tree, this note's are current).

## Summary

Two jobs run the portable target on `windows-latest`. `windows-core`
(`.github/workflows/ci.yml:224-279`) builds `CheapshotPortable`, then gates on two floors steps:
the 23 redaction and ledger suites with per-suite floors
(`ci.yml:252-254`, `scripts/check-redaction-tests.sh:16-17`), and 10 of the redact engine's 11
portable suites with their own floors (all but `CookieChainDifferentialTests`, which
`windows-cookie-fuzz` runs) (`ci.yml:260-262`, `scripts/check-redact-portable-tests.sh:30,37-39`).
That is the proof that the same rules redact the same way on both platforms and that the ledger
reads and writes under Windows ICU (`ci.yml:219-223`). `windows-cookie-fuzz`
(`ci.yml:286-310`) runs the Cookie rule's differential fuzz alone, floor 5, split out because the
fuzz grew past `windows-core`'s 30-minute limit (`ci.yml:281-285,226-229`).

Three steps inside `windows-core` are deliberately not gating: the layout and token suites, the
.NET install, and the `Windows.Media.Ocr` probe (`ci.yml:263-279`). The probe answers one question,
whether `Windows.Media.Ocr` works from a plain unpackaged exe, and always exits 0
(`ci/windows/ocr-probe/Program.cs:1-12,92`); its verdict goes to the run summary
(`Program.cs:84-91`).

Neither job is part of the aggregate `test` check: that job's `needs:` lists only the macOS jobs
(`ci.yml:207-208,283-284`). The floor mechanism is fail-closed on both platforms because
`swift test` exits 0 when its filter matches nothing
(`scripts/check-redaction-tests.sh:4-5`, `scripts/run-slow-suite.sh:2-6`), and the wiring itself
is checked from the Linux `checks` job (`ci.yml:318-319`, `scripts/check-workflows.sh:59,269-341,426-442`).

TLDR: `windows-core` and `windows-cookie-fuzz` gate the portable redaction, ledger and Cookie
fuzz results per suite; the layout, token and OCR-probe steps report but cannot fail the job; no
Windows job feeds the `test` aggregate.

## Jobs

### windows-core (`ci.yml:224-279`)

| Step | Lines | Gates | What it proves | Pinned by |
|---|---|---|---|---|
| Keep LF line endings | `ci.yml:236-237` | yes (plain `run:`) | `git config --global core.autocrlf false`, so golden inputs keep their LF shape and the parity diff fails for the right reason (`ci.yml:234-235`) | no test names the step for this job (only for the fuzz job, `scripts/check-workflows.sh:319`); the golden suite `testGoldenCases` (`Tests/CheapshotPortableTests/GoldenTests.swift:17`) reacts to a wrong shape |
| Checkout | `ci.yml:238` | yes | on a `pull_request` event, with no `ref:`, the test merge commit of the PR into its base, not the PR head; on a push, the pushed commit | SHA-pin checked by `scripts/check-windows-pins.sh:14-23` |
| Install Swift for Windows | `ci.yml:239-243` | yes | toolchain swift-6.4.3-release | `scripts/check-workflows.sh:441` (pin form); no assert on the version value |
| Build the portable target | `ci.yml:247-248` | yes | `Package.swift` declares only `CheapshotPortable` and `CheapshotPortableTests` on Windows (`Package.swift:10-13`, `Package.swift:18` `#if !os(Windows)`) | the suites below cannot run if this fails; no test |
| Redaction and ledger tests | `ci.yml:252-254` | yes | all 23 suites in `scripts/test-floors/redaction/` at their floors, and `testGoldenCases` passed by name (`scripts/check-redaction-tests.sh:29,36-39`) | `scripts/test-check-test-floors.sh` (both check scripts against a stub swift, `:2-5`); no test for `continue-on-error` or `shell:` on this step, so adding `continue-on-error: true` here would still pass (open question 8); `scripts/check-workflows.sh:287` (a step with any `if:` does not count) and `:293` (the run line must be exactly the script for the floor classes to count); `:426-430` (six ledger floor files exist); `:431-437` (ledger classes run only through this script) |
| Redact engine portable tests | `ci.yml:260-262` | yes | the 11 suites in `scripts/test-floors/redact-portable/` at their floors, minus `CookieChainDifferentialTests`, which Windows excludes (`scripts/check-redact-portable-tests.sh:37-39`), plus the three-gate test by name (`:64`) | `scripts/check-workflows.sh:58,75-92` (the step running this script must run exactly it, gate with no `continue-on-error`, have no `if:` and use `shell: bash`); `scripts/test-check-test-floors.sh`; the Git Bash exclusion by the stub-uname block `scripts/check-workflows.sh:344-360` |
| Other portable tests (layout, tokens) | `ci.yml:266-268` | no (`continue-on-error: true`) | `LayoutTests`, `LayoutPitchTests`, `TokensTests`, `TokensEdgeTests` report their results | no test. `scripts/check-workflows.sh:269-298` parses this step's filter, but only to find `Ledger*Tests` classes (which gate through the redaction step above), so dropping `LayoutTests` here or adding an unlisted `Tokens*Tests` class passes it |
| Install .NET | `ci.yml:270-273` | no (`continue-on-error: true`) | dotnet 8.0.x present for the probe | no test |
| Windows.Media.Ocr probe | `ci.yml:277-279` | no (`continue-on-error: true`) | one verdict line, also written to `$GITHUB_STEP_SUMMARY` (`ci/windows/ocr-probe/Program.cs:84-91`) | no test; the probe always exits 0 (`Program.cs:12,92`) |

The job pins: `windows-latest` and a 1 to 60 minute `timeout-minutes`
(`scripts/check-workflows.sh:333-341` vs `ci.yml:225,229`). Its `uses:` steps must each be a
40-hex SHA with a same-line `# vX.Y.Z` comment (`scripts/check-windows-pins.sh:19-23`; the
current pins are `ci.yml:238,240,270`). The script's own behaviour is fixed by 10 fixtures in
`scripts/test-check-windows-pins.sh` (2 pass at `:16,23`, 8 fail at `:30,35,40,45,50,54,58,62`).

### windows-cookie-fuzz (`ci.yml:286-310`)

| Step | Lines | Gates | What it proves | Pinned by |
|---|---|---|---|---|
| Keep LF line endings | `ci.yml:298-299` | yes | same CRLF guard as above | `scripts/check-workflows.sh:319` |
| Checkout | `ci.yml:300` | yes | code arrives (floating `actions/checkout@v4`, unlike `windows-core`) | no test; `check-windows-pins.sh:14` reads only `windows-core` |
| Install Swift, version | `ci.yml:301-307` | yes | toolchain 6.4.3 | no test: no pin script covers this job; the step happens to carry the same pinned `uses:` value as `ci.yml:240`, but nothing keeps them equal |
| Cookie differential fuzz | `ci.yml:308-310` | yes | at least 5 non-skipped tests of `CookieChainDifferentialTests` ran and passed (`scripts/run-slow-suite.sh:29-45`) | `scripts/check-workflows.sh:300-331`: `windows-latest` `:312`, no job `if:` `:313`, no job `continue-on-error` `:314`, not a matrix `:315`, timeout 1 to 60 `:316-317`, no bare `swift test` `:320`, floor at least 3 `:323`, floor equal to `scripts/test-floors/redact-portable/CookieChainDifferentialTests` (5) `:324-327`, step unconditional and `shell: bash` `:329-330`; the counting itself by `scripts/test-check-test-floors.sh` `:137-139` |

The suite is the same `CookieChainDifferentialTests` the floors step excludes on Windows
(`scripts/check-redact-portable-tests.sh:37-39`), so it runs exactly once per PR
(`scripts/check-workflows.sh:300-304`). The differential oracle's content is the Swift test itself
(`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift`).

### What the probe measures

`ci/windows/ocr-probe/Program.cs` decodes the committed fixture
(`ci/windows/ocr-probe/fixture.png`) through WinRT (`Program.cs:38-45`), tries a recognizer for
the user profile languages then en-US (`Program.cs:47-53`), recognizes, and prints per-line shape
only (word count and the first word's bounding box, no text, because CI logs are public;
`Program.cs:59-65`). The verdict is `worked` when the word `cheapshot` is found
(`Program.cs:17,67-68`), `worked-wrong-text` when OCR runs but the word is absent, `needs-packaging`
when the call fails for lack of package identity (HRESULT 0x80073D54, `Program.cs:19,72-77`),
`no-language` when no recognizer exists (`Program.cs:50-53`), `error` otherwise
(`Program.cs:78-82`). It also reports package identity and `MaxImageDimension`
(`Program.cs:29,35`). Word boxes are the layout-relevant output: cell widths for the portable
layout (`Program.cs:61`). No test pins any verdict; the step cannot fail the job
(`ci.yml:277-278`).

The fixture is drawn by `ci/windows/make-ocr-fixture.swift`, a macOS-only script (its line 1): a
900x220 white image with two dark lines, "cheapshot windows ocr probe" and
"let total = price * 42" (`make-ocr-fixture.swift:12,30-31`), written as PNG
(`make-ocr-fixture.swift:33-36`). The expected word ties it to the probe
(`make-ocr-fixture.swift:4` and `Program.cs:17`). Regeneration is one command
(`make-ocr-fixture.swift:3`); nothing checks the committed PNG against a rerun, no test.

## What gates and what does not

1. Gating, in `windows-core`: the autocrlf, checkout, toolchain, build, and the two floors steps
   (`ci.yml:236-262`; none carries `continue-on-error` or `if:`). Gating, in `windows-cookie-fuzz`:
   every step, the fuzz most specifically (`ci.yml:298-310`; `scripts/check-workflows.sh:329-330`
   keeps the fuzz step unconditional).
2. Non-gating, all inside `windows-core`: layout and tokens, the .NET install, the probe
   (`ci.yml:266-279`). The comments say why: the ledger suites already gate through the redaction
   step (`ci.yml:263-265`), and a failed .NET install must not fail the job (`ci.yml:269`).
3. Floors are cross-platform minima. Each floor equals the number of tests that build on Windows,
   so tests behind Apple-only guards are out of the count: `FlatPDFCheckTests` is 38 where macOS
   has 39 (`scripts/test-floors/redact-portable/FlatPDFCheckTests:1-2`), `JPEGScanVerifierTests` 22
   of 31 (`:1-2`). Moving a test behind an Apple-only guard means lowering its floor
   (`ci.yml:256-258`, `scripts/check-redact-portable-tests.sh:8-9`).
4. The fail-closed property: a renamed or compiled-out suite fails the floors step, not just a
   wrong answer (`scripts/check-redaction-tests.sh:36-39`,
   `scripts/check-redact-portable-tests.sh:73-76`, `scripts/run-slow-suite.sh:43-45`). Skipped
   tests do not count toward a floor (`scripts/run-slow-suite.sh:29-38`).
5. The structure itself gates from Linux: the `checks` job runs `scripts/check-workflows.sh`
   (`ci.yml:318-319`), which holds every Windows assert listed in the two tables and calls
   `scripts/check-windows-pins.sh` and its fixture test
   (`scripts/check-workflows.sh:441-442`; header of `check-windows-pins.sh:2-4` names CHE-46).
   So a future `ci.yml` edit that drops the floors step, un-pins an action or moves the fuzz out
   of its job fails CI even though the Windows result itself is a number.
6. Neither Windows job is inside the `test` aggregate (`ci.yml:208`), so on a PR the `test` check
   can be green while a Windows job is red; the two jobs report their own check names
   (`ci.yml:283-284`). Whether they are marked required is branch-protection state, not repo
   state.
7. Both jobs trigger on push to `main` and on pull requests (`ci.yml:3-8`) and, unlike
   `test-core`, carry no docs-only skip (`ci.yml:224,286` have no job-level `if:`; the macOS gate
   is `ci.yml:45`). A docs-only PR still pays for the Windows runs.

## Open questions

1. **The autocrlf step is pinned for only one of the two jobs.**
   `scripts/check-workflows.sh:319` requires it in `windows-cookie-fuzz`; nothing requires it in
   `windows-core` (`:333-341` checks runner and timeout only). It fails loudly through the golden
   diffs, but with the "wrong reason" the `ci.yml:234-235` comment warns about. Worth a matching
   assert?
2. **`windows-cookie-fuzz` keeps a floating `actions/checkout@v4` (`ci.yml:300`).**
   `scripts/check-windows-pins.sh:14` reads only the `windows-core` job, so the fuzz job's
   checkout can move under a retagged `v4`. Recorded as finding 4 of docs/analysis/review-PR-186.md
   (`:26`) and the first Follow-up in docs/analysis/ci-inventory.md:86. Deliberate scope or to
   widen?
3. **The pin check is loose in two named ways.** The `# vX.Y.Z` comment may sit on any line of the
   file that carries the same `uses: <value>` text, not necessarily the `windows-core` step it
   belongs to (`scripts/check-windows-pins.sh:18-22`; review-PR-186 `:22`),
   and the tag-to-SHA mapping is not re-verified (`scripts/check-windows-pins.sh:20-21`;
   review-PR-186 `:24`). Both fail closed on the SHA length itself. Cheap to tighten; needed?
4. **The fuzz job's 45-minute limit is stale by its own note.** The comment says the post-CHE-402
   time is "not yet measured: read it off the first green run" (`ci.yml:288-291`).
   `scripts/check-workflows.sh:316-317` pins only the range 1 to 60, so any value passes. Is there
   a measured number to bake in?
5. **The probe's verdict is read by humans only.** It lands on stdout and the run summary
   (`Program.cs:84-91`) but no step greps it and no test compares it; the expected `worked`
   outcome lives in the header comment (`Program.cs:6-8`). Should a later change assert the
   verdict, or is the spike done?
6. **The not-gating layout and tokens step is pinned by nothing.**
   `scripts/check-workflows.sh:287-298` enumerates only `Ledger*Tests` classes, so neither the
   step's class list nor its pass counts are checked (`ci.yml:266-268`). On macOS the suites run
   inside the plain `swift test` step (`ci.yml:86`), which fails on a failing test but has no
   floor for them. Intended, since the suites are macOS-dominated?
7. **The committed fixture has no regeneration check.** `make-ocr-fixture.swift` is macOS-only
   (`:1`) and `windows-core` runs on `windows-latest`, so no job reruns it against
   `ci/windows/ocr-probe/fixture.png`; a text edit without a redraw is invisible until the probe
   returns `worked-wrong-text`. The `checks` job cannot host it: it runs on `ubuntu-latest`
   (`ci.yml:313`), and the script imports CoreGraphics, CoreText and ImageIO
   (`make-ocr-fixture.swift:6-9`). A check would need a macOS job, and font rendering differences
   would make a byte compare brittle; worth it?
8. **The redaction and ledger step is not pinned as gating.** The `scripts/check-workflows.sh:75-92`
   loop covers only steps that run `scripts/check-redact-portable-tests.sh` (`:58`, `:85`). For
   `scripts/check-redaction-tests.sh` (`ci.yml:252-254`) the only checks are no `if:` (`:287`) and
   the exact run line (`:293`), so `continue-on-error: true` on it would pass the Workflow check and
   the Windows golden redaction cases and validators would stop gating. Should the loop cover both
   scripts?
