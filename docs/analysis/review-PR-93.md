# Advisory review: PR #93, release 0.6.6 and plugin 0.1.5, Homebrew tap render

Reviewed commit: `519f1b5f7209c8e9f2b7781fec556ff2d0a11c18`, "release: prepare 0.6.6 and plugin 0.1.5, and get jq into the Homebrew tap (#93)", 2026-11-30.
Scope: advisory only. It ships nothing and does not stand in for pre-push-review. This is a static read of the commit and the tree at HEAD `e6b98f94`. `git diff 519f1b5 e6b98f94` is empty for `.github/workflows/release.yml`, `scripts/render-formula.sh`, `scripts/check-formula.sh`, `packaging/homebrew/`, `docs/release.md`, `Makefile` and `Sources/CheapshotCore/Version.swift`, so the line numbers below hold at both commits. `scripts/check-workflows.sh` and `.github/workflows/ci.yml` changed after the commit: the tap checks in `check-workflows.sh` (lines 17 to 21) are unchanged, and `ci.yml` lines are cited from `e6b98f94`. No build or test suite was run. The tap guard's shell (`.github/workflows/release.yml:150-162`) was copied verbatim into a throwaway script and run over a table of versions with GNU sort 9.12 (the coreutils `sort` an ubuntu-latest runner uses) and with macOS's sort; both gave the same results, quoted below. `scripts/render-formula.sh` was run with throwaway checksums for the render claims.

## Summary

The commit prepares 0.6.6 and plugin 0.1.5, rewrites the release workflow's tap job, and adds `scripts/render-formula.sh`.

What it changes:

- `Sources/CheapshotCore/Version.swift:8` bumps the base version to 0.6.6, and `Tests/CheapshotCoreTests/VersionTests.swift` follows.
- `plugin/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` move to 0.1.5.
- `.github/workflows/release.yml:119-173` replaces mislav/bump-homebrew-formula-action with a job that downloads the release's checksum (`:126-134`), renders the tap formula (`:142`), clones the tap (`:143`), reads the tap's current version (`:144`), refuses a lower version (`:148-165`), copies the rendered file over the tap's (`:166`), exits early when the tap already matches (`:168`), and commits and pushes to `main` (`:172-173`). Prerelease tags, meaning any tag with a `-`, are skipped at `:121`.
- `scripts/render-formula.sh:1-21` is new. It validates the tag (`:12`) and the sha256 (`:14`), requires exactly one url and one sha256 line in the source (`:19-20`), and prints the source with only those two lines replaced (`:21`).
- `packaging/homebrew/cheapshot.rb:4` moves the placeholder url to v0.6.6, and `:16` makes the formula test version-agnostic with `version.to_s`. `depends_on "jq"` at `:8` was already in the packaging file before this commit; what the commit changes is that the tap now receives it, because the whole file is rendered instead of only url and sha256 being bumped.
- `scripts/check-formula.sh:8-20` widens the url check to any X.Y.Z, requires jq, and exercises the render with a fixed tag and checksum. `scripts/check-workflows.sh:17-21` asserts the tap job's shape by grep.

Overall the render is a deterministic two-line swap, so the job is idempotent for a rerun of the same tag: rendering v0.6.6 twice with the same checksum gave byte-identical files (measured), the guard allows an equal version, and `git diff --quiet` at `.github/workflows/release.yml:168` exits before committing. The downgrade guard refuses a lower X.Y.Z (0.6.6 to 0.6.5 and 0.6.10 to 0.6.9 refused, 0.6.9 to 0.6.10 allowed, measured) and allows a final over an rc of the same X.Y.Z that the tap may still hold from before this commit. The focus item, refusing an rc after its final, is real but is enforced by the prerelease skip at `:121`, not by the guard: no tag with a `-` ever reaches the guard, so its prerelease branches at `:157-160` are dead code in this job (risk 1). The other gaps are that the guard and the job's skip and idempotence paths are only grepped, not tested, plus a race between concurrent tags and stale documentation.

## Correctness risks

1. **The guard's rc branches can never run.** `.github/workflows/release.yml:121` skips the whole tap job for any tag containing `-`, so `new` at `:146` never has a prerelease part and `ns` at `:151` is always empty. The `elif` at `:157` (final in the tap, rc tagged: refuse) and the one at `:159` (two rcs compared with `sort -V`) both require a non-empty `ns`, so neither can be reached. Run in isolation, the copied guard does what the commit message's second bullet says (`0.6.6` to `0.6.6-rc1` refuse, `0.6.6-rc2` to `0.6.6-rc1` refuse, `0.6.6-rc1` to `0.6.6-rc2` allow; measured), but the commit's third bullet added the `:121` skip on top of it, which makes those rows unreachable. Nothing ships wrong today: a final after the same version's rc is still kept out of the tap, by the skip. The risk is that the code and the `check-workflows.sh:19` grep read as a tested rc guarantee that the job never exercises, and that the branches would start to matter, possibly in surprising ways, if `:121` is ever narrowed (risk 8).

2. **Concurrent tags race the tap push.** `.github/workflows/release.yml` has no `concurrency` block (its trigger is `:9-11`), so two tags pushed close together start two tap jobs. Both clone the tap at the same HEAD (`:143`), the first push to `main` succeeds (`:173`), and the second is a non-fast-forward rejection, so a release that built and published correctly ends red at the tap. Recovery is a rerun of the failed job, because the new clone then sees the first commit and the guard allows the same or a higher version (an older tag's rerun is refused, which is also the right end state). Severity: medium, self-healing but noisy.

3. **The tap version is read with a shape-sensitive sed.** `.github/workflows/release.yml:144` extracts the version from a line that must start with exactly two spaces and contain `/download/v<version>/`. A tap formula re-indented to four spaces gives an empty `cur` (measured), which fails the job at `:145` on every later release until the tap is put back into render shape. Failing closed is right, but it makes the tap's formatting a release dependency. The manual path at `docs/release.md:124` (used when `COMMITTER_TOKEN` is absent) copies `packaging/homebrew/cheapshot.rb`, so it keeps the shape; the exposure is a hand edit or formatter run that changes indentation.

4. **The guard refuses an older final, including a legitimate rebuild.** `.github/workflows/release.yml:156` and `:163-165` fail the job when the tap is at a higher X.Y.Z. Tagging an older version after the tap has moved past it therefore fails. That matches `docs/release.md:31`, but a rebuilt old version then needs a new version number or a manual tap edit. Intentional, and worth documenting.

5. **A tap-only change is now overwritten.** `.github/workflows/release.yml:166` copies the rendered packaging file over the tap's formula, so any change made directly in the tap is lost at the next tag. `packaging/homebrew/README.md:3` names packaging as the source of truth, so this is the design, but a hotfix applied only to the tap will disappear.

6. **The tap job never parses or styles the rendered file before pushing.** The write step (`.github/workflows/release.yml:142-166`) relies on `scripts/check-formula.sh` having run on the tagged commit. That check runs in CI's `test-core` job on a push to main or a pull request (`.github/workflows/ci.yml:3-8`, `:65-66` at `e6b98f94`), not in `release.yml`, whose release job runs only `make build check` (`:41`; `Makefile:33-40` does not call `check-formula.sh`). A tag placed on a commit whose CI never ran would push an unvalidated formula. The render only changes two values, so the severity is low, and one `ruby -c rendered.rb` would close it.

7. **The commit stages every tracked change in the clone.** `.github/workflows/release.yml:172` uses `git commit -am`, so it commits anything that differs in the fresh tap clone, not only the formula. Today only the formula differs (`rendered.rb` is written outside the clone), so it is safe; it would sweep in any other change that appeared in the clone.

8. **Hyphenated hotfix tags never reach brew users, and narrowing the filter alone would not fix that.** The prerelease filter `!contains(github.ref_name, '-')` at `.github/workflows/release.yml:121` also matches a tag such as v1.0.0-hotfix, so that tag gets a GitHub release but no tap write. `docs/release.md:31` only promises this for rc tags, so the behavior is broader than the doc says. If `:121` were narrowed to rc tags only, the guard would then see `1.0.0` to `1.0.0-hotfix` and refuse it at `:157-158`, because it treats any suffix as a prerelease below the final (measured with the copied guard).

9. **The checksum comes from the published asset, not from the zip that was built.** `.github/workflows/release.yml:131-134` downloads the `.sha256` asset and trusts it. The release job computed that file at `:96-99`, but the tap job has no cross-check. If only the `.sha256` asset were replaced between the two jobs, brew would fail with a checksum error at install time; if the zip and its `.sha256` were both replaced consistently, brew would install the replacement without complaint. Either needs write access to the repository's releases, so the severity is low.

## Test gaps

1. **The downgrade guard has no test.** It is inline shell at `.github/workflows/release.yml:148-165`. `scripts/check-workflows.sh:19` only greps for the refusal message, so an inverted comparison or a wrong variable still passes CI. The reachable cases that need pinning: 0.6.5 to 0.6.6 allow, 0.6.6 to 0.6.5 refuse, 0.6.9 to 0.6.10 allow, equal allow, and an rc held in the tap followed by its final allow. The rc-tag rows (final to rc, rc to rc) are unreachable while `:121` skips hyphenated tags (risk 1); pin them only if the branches are kept on purpose.

2. **No prerelease render test.** `scripts/check-formula.sh:14` renders only `v9.8.7`, while `scripts/render-formula.sh:12` accepts any `-[A-Za-z0-9.]+` suffix (`v0.6.6-rc.1` and `v1.0.0-hotfix` both render, measured). The tap job never passes such a tag today, so this only matters if `:121` changes. Separately, the url regex at `scripts/check-formula.sh:8` only matches a final X.Y.Z, so an rc placeholder in `packaging/homebrew/cheapshot.rb:4` would fail check-formula even though the render supports it.

3. **No test of the tap-version extraction.** The sed at `.github/workflows/release.yml:144` is exercised only against the live tap. A fixture formula with different indentation, or with a missing url line, would show the failure before a tag does.

4. **No test of the idempotence path.** The diff-count check at `scripts/check-formula.sh:18` limits how much the render changes, but nothing renders twice or asserts that the second output is byte-identical (it is today, measured, because the render is a pure `sed`). Nothing tests the `git diff --quiet` branch at `.github/workflows/release.yml:168` either.

5. **No test of the prerelease skip.** `scripts/check-workflows.sh:20` greps the expression text at `.github/workflows/release.yml:121`; it never evaluates it.

6. **No test that the formula test stays version-agnostic.** `packaging/homebrew/cheapshot.rb:16` uses `version.to_s`, but `scripts/check-formula.sh:11` only greps for `--version`. A re-hardcoded `assert_match "0.6.6"` would pass and then break at the next tag.

7. **The packaging placeholder version is never compared with the binary's version.** `scripts/check-formula.sh:8` accepts any X.Y.Z, and `Sources/CheapshotCore/Version.swift:8` is not read, so `packaging/homebrew/cheapshot.rb:4` can drift from the version the binary reports. Cosmetic for the tap, because the render overwrites the url, but it hides a forgotten bump.

8. **The render check does not prove which lines were removed.** `scripts/check-formula.sh:18` asserts four changed lines, and the greps at `:15-17` assert that the new url, the new sha256 and jq are present. Together they do not prove that the old url and sha256 lines are gone or that every other line survived. A render that kept the old url line, added the new one, and dropped `depends_on macos: :ventura` still counts four and passes all three greps (measured with a hand-built output); `:7` checks `:ventura` only in the source file, not in the render. A line-by-line comparison of the render against the source with only lines 4 and 5 substituted would close it.

9. **The style gate depends on brew being present.** `scripts/check-formula.sh:21-24` runs `brew style` only when brew is on the PATH, and it styles the rendered test copy rather than the tap's committed file. CI runs the script on `macos-latest` (`.github/workflows/ci.yml:46`), which ships Homebrew, so CI does run the style check; a local run without brew skips it silently.

10. **The guard's version ordering is not pinned by CI.** The live comparison is X.Y.Z only (`.github/workflows/release.yml:156`, using `higher` at `:152`), where `sort -V` orders numerically as expected. The prerelease comparison at `:160` is unreachable (risk 1), and it would not be semver if it ran: both GNU and macOS `sort -V` rank `-rc1` below `-rc.1`, while semver ranks `rc.1` below `rc1` (measured for sort). Nothing pins either ordering.

11. **The render's drift refusals are untested.** `scripts/render-formula.sh:19-20` refuses a source with zero or two url or sha256 lines, but `scripts/check-formula.sh` exercises only the bad tag (`:19`) and bad sha256 (`:20`) refusals, so removing the line-count checks would keep CI green.

## Follow-ups

1. Extract the guard into a script (for example `scripts/tap-version-guard.sh`) that prints allow or refuse, call it from `.github/workflows/release.yml`, and test it with the table in test gap 1. In the same change, decide whether the unreachable rc branches at `:157-160` are deleted or kept on purpose for a future change to `:121`; if kept, test them too.

2. Serialize tap writes in `.github/workflows/release.yml` with a shared `concurrency` group and `cancel-in-progress: false`, or retry the push once after re-cloning, so two tags cannot reject each other.

3. Run `ruby -c rendered.rb` (and `brew style` when brew is available) in the tap job before the copy at `.github/workflows/release.yml:166`.

4. Make the tap version read tolerant of formatting, either by parsing the url with ruby or by allowing leading whitespace in the sed at `.github/workflows/release.yml:144`, so a formatted tap does not block releases.

5. Update `docs/release.md` for the new behavior. Line 99 still says an rc bumps the tap, and line 103 still says to look for `Skipping:`; neither is true now. Line 86 still explains the 0.0.0 seed through the old action's downgrade warning. Line 31 is correct and should be the only description.

6. Add the render tests from test gaps 4, 8 and 11 to `scripts/check-formula.sh`: render twice and compare, compare every non-url, non-sha256 line with the source, and feed a source with two url lines.

7. Decide whether a hyphenated hotfix tag should reach the tap. If it should, narrowing the filter at `.github/workflows/release.yml:121` to an rc pattern is not enough: the guard at `:157-158` must also stop treating a non-rc suffix as below the final (risk 8).

8. Document that a tap-only edit is overwritten by the next release (risk 5) and that a rebuild of an older version needs a new number (risk 4).

## Verdict

sound with follow-ups.

The tap job does what the commit promises for the tags it handles: it writes the whole packaging formula with only url and sha256 swapped, refuses a lower X.Y.Z, allows a final over an rc held in the tap, and reruns of the same tag are a no-op (the render is byte-identical and `git diff --quiet` exits). An rc after its final never reaches the tap, but that comes from the prerelease skip at `.github/workflows/release.yml:121`; the guard's own rc branches are unreachable and should be either removed or deliberately kept and tested. The other gaps are that the guard and the job's skip and idempotence paths are only grepped, not tested, check-formula's line count does not prove which lines changed, plus the concurrent-tag race and stale doc lines. None of them ships a wrong formula today.
