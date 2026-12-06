# Advisory review: PR #92, task board naming in three comments

Reviewed commit: `905f6fa918913ba1c758bd29da43b4bb44f47ee0`, "chore: name the task board generically in three comments (#92)", 2026-11-30.
Scope: advisory only. It ships nothing and does not stand in for pre-push-review. Reviewed commit `905f6fa9`; current tree origin/main `6f0ac742`. This is a static read of the commit and the tree at `905f6fa9`; the current tree was checked where a line moved after the commit, and each risk and gap ends with its state there (added in the Claude review). The builder reports running `swift build --build-tests` and `swift test --filter PDFPixelSizePinTests` with 8 tests and 0 failures; not rerun in the review. A case-insensitive `git grep` for the self-hosted service name that #92 removed returns no match at `905f6fa9` and none at `6f0ac742`. This review does not spell that name, so it does not undo #92.

## Summary

The commit changes three lines in three files and nothing else:

- `docs/analysis/CHE-143-followups.md:3` changes "Card: <service name> CHE-143" to "Card: CHE-143 on the task board".
- `docs/analysis/CHE-143-pixelsize-pins.md:3` changes "Card: <service name> CHE-197" to "Card: CHE-197 on the task board".
- `Tests/CheapshotPortableTests/RedactorTests.swift:68` at `905f6fa9` (line 111 at HEAD) changes "<service name> Fleet #319" to "Task board, Fleet card #319".

The commit message's claim holds. The change is comment and doc text only: the test diff replaces a `//` line and leaves the test body and every expected string alone. The count is three comment-like lines, two of which are doc headers, which the body states exactly. No source or test behaviour changes, so no existing expected output is touched.

The version, date and changelog claims agree with each other and with the code at that commit:

- `Sources/CheapshotCore/Version.swift:8` reads `cheapshotBaseVersion = "0.6.5"`, and `CHANGELOG.md:11` heads the released section `## 0.6.5 (2026-11-29)`. The commit is dated 2026-11-30, one day after the release, so it sits under the Unreleased section.
- `plugin/.claude-plugin/plugin.json:4` and `mcp/package.json:3` both read 0.1.4, matching the changelog's "plugin 0.1.4 ... together with cheapshot-mcp 0.1.4" at `CHANGELOG.md:13`.
- The Unreleased CHE-147 entry at `CHANGELOG.md:9` matches the hook code at `plugin/hooks/cheapshot-read.sh` and its test at `plugin/tests/test-hook.sh:1146` ("did not finish reading ... in time").
- PR #92 adds no changelog entry. That matches the convention of the two nearby docs and tests PRs: #83 (`143f96c7`) and #86 (`a1bb190c`) touched no `CHANGELOG.md`.

The two analysis docs it edits are the only place a tree claim goes wrong, and the errors are stale or wrong code citations they already carried, not anything #92 introduces:

- The pixel-size doc's commit pin is accurate. `git diff 2b15cbe 905f6fa9 -- Sources/CheapshotCore/PDF/PDFSource.swift` is empty, and the doc's guard citations (`PDFSource.swift:111`, `:112`, `:107-109`, `:213`) match that file at `905f6fa9`.
- The same doc's "All eight pins pass on main" and "eight tests, zero failures" claims hold: `Tests/CheapshotCoreTests/PDFPixelSizePinTests.swift` has 8 tests at that commit and the builder reports that the filtered run passed 8 of 8 (not rerun in the review).
- The "2026-11-28 comment" at `docs/analysis/CHE-143-followups.md:3` is the one date the tree cannot prove. The doc itself landed in `b2348f07` on 2026-11-29, so the date is not contradicted; it just has no tree evidence.

## Correctness risks

1. **The Layout citations point 40 lines above the code.** `docs/analysis/CHE-143-followups.md:49-50` says the fence lines are inserted by `Layout.textParts` (`Sources/CheapshotPortable/OCR/Layout.swift:329`) and joined by `Layout.text` (`Layout.swift:322`). At `905f6fa9`, `textParts` is at `Sources/CheapshotPortable/OCR/Layout.swift:369` and `text` at `:362`; at HEAD they are at `:393` and `:386`. The refs were correct when the doc landed in `b2348f07` and moved with `d4b363ec` (#77), so a reader following them at the commit lands in the wrong functions. Current tree: still wrong; the doc is unchanged at `6f0ac742`, where the functions sit at `Layout.swift:393` and `:386`.

2. **The process citation is wrong from the start.** `docs/analysis/CHE-143-followups.md:16` says `PDFSource.process` throws instead of trapping (`Sources/CheapshotCore/PDF/PDFSource.swift:102`). At `905f6fa9`, line 102 is a line of the `pixelSize` doc comment; `process` is at `PDFSource.swift:117` and the `throw` is at `:120`. `PDFSource.swift` did not change between `b2348f07` and `905f6fa9`, so this ref was wrong when the doc was written, not drifted. Current tree: still wrong; `process` is at `PDFSource.swift:141` at `6f0ac742`.

3. **The Masker citations point into unrelated functions.** `docs/analysis/CHE-143-followups.md:155-157` cites `Masker.mask` at `Sources/CheapshotCore/Mask/Masker.swift:590`, `Masker.paint` at `:545`, `findBoxes` at `:138`, and the add-only-uncovered-boxes step at `:611-621`. At `905f6fa9`, line 590 is the end of `dedupe`, `mask` is at `Masker.swift:656` (with the internal overload at `:660`), line 545 is inside the `unaccounted` doc comment, `paint` is at `:611`, `findBoxes` is at `:147` and `:152`, and the uncovered-box filter is at `:682` with `boxes += fresh` at `:696`. The refs were correct at `b2348f07` and moved with `5ac96dcb` (#78). Current tree: still wrong; at `6f0ac742` `mask` is at `Masker.swift:993`, `paint` at `:710` and `findBoxes` at `:121`.

4. **The `page.draw` citation is wrong from the start.** `docs/analysis/CHE-143-followups.md:190` says `renderCropBox` draws the page with `page.draw(with: .cropBox, to: ctx)` at `Sources/CheapshotCore/PDF/PDFSource.swift:246`. At `905f6fa9`, line 246 is `ctx.setFillColor(...)` and `page.draw` is at `:249`. That file did not change between `b2348f07` and `905f6fa9`, so this ref was wrong when written. Current tree: still wrong (the doc is unchanged at `6f0ac742`, where `page.draw` is at `PDFSource.swift:283`).

5. **Low: the font-metrics citation is one line past the claim.** `docs/analysis/CHE-143-followups.md:152` cites `Sources/CheapshotCore/PDF/PDFLayerBoxes.swift:24` for the claim that a box comes from font metrics and a Type3 font or `Tz`/`Tc` scaling can leave ink outside it. That sentence is at `PDFLayerBoxes.swift:22-23`; line 24 is the separate instruction that the caller must still OCR-check the painted raster. Current tree: unchanged doc, same off-by-one.

No risk comes from the changed lines themselves. All five are citations in the two docs' bodies, and every one is a pointer error, not a wrong behavioural claim.

## Test gaps

1. **Nothing pins the analysis docs' line references.** CI at `.github/workflows/ci.yml:27-36` runs `swift test` and three shell checks, and none reads `docs/analysis/`. The refs in `docs/analysis/CHE-143-followups.md:49-50` and `:155-157` therefore drifted from correct to wrong with no red build. The current tree shows the same silence: `Sources/CheapshotPortable/OCR/Layout.swift:393` and `Sources/CheapshotCore/Mask/Masker.swift:993` are now further from the cited numbers.

2. **The pin suite has no floor.** `scripts/check-redact-portable-tests.sh:17-18` keeps a per-suite floor for the redact suites, so a deleted suite fails even when the total looks fine. `PDFPixelSizePinTests` has no such floor: `swift test` at `.github/workflows/ci.yml:28` stays green if a pin test is deleted, although `docs/analysis/CHE-143-pixelsize-pins.md:78` promises "eight tests, zero failures". Current tree: still true; `scripts/test-floors/` at `6f0ac742` has no entry for `PDFPixelSizePinTests`.

3. **No gate keeps the service name out.** The removal is a one-off edit. The checks that run in `.github/workflows/ci.yml:31-36` (portable-test floors, `make build check`, the formula check) never grep prose, so a future doc or comment can reintroduce the name without a red build. The claim that the tree is clean rests on a `git grep` for the name returning nothing at `905f6fa9`, not on CI. Current tree: still true; no check greps prose at `6f0ac742`.

4. **The changed test comment is not asserted, but it does not need to be.** It describes behaviour that `testAnthropicKeyGetsItsOwnLabel` at `Tests/CheapshotPortableTests/RedactorTests.swift:69` already pins. A comment edit cannot change a test result, so this is not a gap in coverage; it is recorded here only to say the comment change was checked against the test it describes.

## Follow-ups

1. Correct the citations in `docs/analysis/CHE-143-followups.md` in one pass, using the current tree `6f0ac742`: line 16 to `PDFSource.swift:141` (or `:145` for the throw), lines 49-50 to `Layout.swift:393` and `:386`, lines 155-157 to `Masker.swift:993`, `:710`, `:121`, and `:1090` for the uncovered-box filter with `boxes += fresh` at `:1105`, line 190 to `PDFSource.swift:283`, and line 152 to `PDFLayerBoxes.swift:22-23`. For the record, at `905f6fa9` the same targets were `PDFSource.swift:117` (`:120`), `Layout.swift:369` and `:362`, `Masker.swift:656`, `:611`, `:147`, `:682` and `:696`, and `PDFSource.swift:249`.

2. Decide whether the remaining "Fleet" in `Tests/CheapshotPortableTests/RedactorTests.swift:68` (line 111 at HEAD) should also go generic. The commit removed the service name only; "Fleet" is the board's project name, so the line still names an internal thing. The doc headers also keep CHE-143 and CHE-197 card ids, which is presumably intended.

3. Add a cheap guard for the docs: a grep in the test job for the service name, and optionally a small script that checks `file:line` citations in `docs/analysis/` resolve to a file that exists and has that many lines. The second would not catch a moved function, but it would catch a deleted file or an out-of-range line.

4. If the 2026-11-28 comment date matters to the card's history, confirm it against the card itself; the tree only shows the doc landing on 2026-11-29.

5. Consider a per-suite floor for `PDFPixelSizePinTests`, the way `scripts/check-redact-portable-tests.sh:17-18` does it, so the doc's eight-test promise is enforced rather than assumed.

## Verdict

sound with follow-ups.

PR #92 does exactly what it says: three comment or header lines, no code, no test expectation, and no service name left in the tracked tree at `905f6fa9` or HEAD. Its version, date and changelog claims agree with `Version.swift`, `plugin.json`, `mcp/package.json` and the changelog, and adding no changelog entry matches the docs and tests PRs around it. The follow-ups are the stale or wrong code citations the two analysis docs already carried from `b2348f07`, which #92 inherited and did not introduce; they misdirect a reader but assert nothing false about behaviour.
