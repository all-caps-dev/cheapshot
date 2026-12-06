# Docs check: release runbook against the release and npm-publish workflows

Read-only check, CHE-565. Sources read in full: `docs/release.md`, `.github/workflows/release.yml` and `.github/workflows/npm-publish.yml`. Line numbers are from the files at `6f0ac742`. Scope: built on `6f0ac742` and checked by the review against the current tree origin/main `6f0ac742` (no reviewed commit; the branch adds only this doc). Nothing here changes a source, test, doc or workflow file.

## Summary

- The runbook keeps the v0.5.0 setup (`docs/release.md:42-113`) and labels it a record "as written" (`docs/release.md:7`), so steps 0-9 are not live instructions; they are stale if anyone reuses them, because the release workflow replaced the tap bump action with `scripts/render-formula.sh` and now skips the tap for prerelease tags (`release.yml:112-121`). Step 8's release-candidate dry run therefore no longer exercises the tap (`docs/release.md:99`, `docs/release.md:103`, `docs/release.md:105`).
- The current "Binary release order" (`docs/release.md:27-31`) matches the workflow's `v*` tag trigger and release assets, but omits the `secrets` probe job and the `make build check` gate (`release.yml:19-32`, `release.yml:41`).
- The "cheapshot-mcp release order" (`docs/release.md:33-40`) matches the tag and package check (`npm-publish.yml:36-39`) but understates the workflow: it also runs `check-mcp.sh`, needs npm 11.5.1 or later, and publishes through OIDC with no stored token (`npm-publish.yml:4-7`, `npm-publish.yml:12-14`, `npm-publish.yml:31-44`).
- No workflow step compares the binary's version to the tag: `release.yml:41` builds whatever `cheapshotBaseVersion` holds (`Sources/CheapshotCore/Version.swift:8`), and the current binary order does not mention the bump (`docs/release.md:29`).

## Runbook steps the workflows no longer do

1. **Step 8 expects an rc tag to bump the tap.** `docs/release.md:99` says the tap job "bumps the seeded `0.0.0` formula to `v0.5.0-rc1` and commits that to homebrew-tap". `release.yml:121` runs the tap job only when `tap == 'true' && !contains(github.ref_name, '-')`, so an rc tag skips it entirely. That matches the runbook's own newer section at `docs/release.md:31` ("a prerelease tag ... never touches the tap", earlier in the file), so step 8 contradicts it. The brew install check at `docs/release.md:105` then installs the tap's last final version, not the rc, so it does not test the rc build. Step 8's rollback (`docs/release.md:109`) is now unsafe: it reverts the tap's `HEAD` commit, but an rc writes no tap commit, so that revert would undo the last final release's formula.

2. **Step 8 checks the tap log for `Skipping:`.** `docs/release.md:103` requires "The tap job log does not contain `Skipping:`". That string was the old `mislav/bump-homebrew-formula-action` green downgrade warning; `release.yml:112-118` records that the action was replaced after v0.6.5, and the current tap job (`release.yml:142-165`) never prints `Skipping:`. It exits 1 on a downgrade (`release.yml:163-165`) and does not run at all for an rc tag (`release.yml:121`), so the check passes vacuously.

3. **Step 6.2's seed rationale no longer applies.** `docs/release.md:86` seeds the tap at 0.0.0 because `mislav/bump-homebrew-formula-action` "refuses a bump it sorts as a downgrade, and it reports that refusal as a green `Skipping:` warning". The current tap job does not use that action (`release.yml:112-118`) and refuses a downgrade by exiting 1 (`release.yml:163-165`), so the 0.0.0 seed is no longer needed to make the first final bump work.

4. **Step 9.1's version instructions are stale.** `docs/release.md:112` says to set `cheapshotVersion` to 0.5.0, update `testVersionConstant`, run `swift test`, and that "The version string is `0.5.0-dev` until this step by spec." The constant to change is `cheapshotBaseVersion` (`Sources/CheapshotCore/Version.swift:8`); `cheapshotVersion` is derived (`Sources/CheapshotCore/Version.swift:9`), and the source tree reports the bare base version with no `-dev` suffix (`Tests/CheapshotCoreTests/VersionTests.swift:9`, `Tests/CheapshotCoreTests/VersionTests.swift:12-16`). The release workflow's build gate is `make build check` (`release.yml:41`), and `check` does not run tests (`Makefile:33-40`), so `swift test` is not part of the release workflow.

5. **The npm order says the publish workflow "checks only" the tag.** `docs/release.md:38` says "`npm-publish.yml` checks only that the tag matches `mcp/package.json`, builds that commit and publishes with provenance." `npm-publish.yml:41-44` also runs `../scripts/check-mcp.sh`, which runs npm ci, npm test and a pack-content check (`scripts/check-mcp.sh:7-17`), and `npm-publish.yml:31-34` enforces npm 11.5.1 or later. "Checks only" is no longer true.

## Workflow steps the runbook omits

1. **The `secrets` probe job.** `release.yml:19-32` turns secret presence into `sign` and `tap` outputs; `release.yml:44`, `release.yml:60` and `release.yml:80` branch on `sign`, and `release.yml:121` on `tap`. The runbook describes the six Apple secrets (`docs/release.md:70-82`) and the ad-hoc fallback (`docs/release.md:122`) and does say that signing runs only with the six secrets and the tap bump only with `COMMITTER_TOKEN` (`docs/release.md:122`, `docs/release.md:124`), but it never names the probe job or explains that job-level `if` reads its outputs.

2. **The build gate.** `release.yml:41` runs `make build check`; the runbook's step 9.1 says `swift test` (`docs/release.md:112`) and never mentions the universal-binary, minos 13.0 and build-stamp checks in `make check` (`Makefile:33-40`).

3. **The notarytool invocation and its failure path.** `release.yml:72-76` submits with `--wait --timeout 30m --output-format json` and fails the job unless the JSON status is Accepted. Runbook step 8 verify 1 (`docs/release.md:102`) checks the Accepted outcome but not the timeout or the JSON output.

4. **Release-note content and release flags.** `release.yml:77` writes "Signed with Developer ID and notarized by Apple."; `release.yml:87-94` writes the ad-hoc note; `release.yml:108-110` sets `generate_release_notes: true`, `fail_on_unmatched_files: true` and `prerelease: ${{ contains(github.ref_name, '-') }}`. Runbook step 8 (`docs/release.md:98-99`) mentions none of these; the unsigned-path section says only that the ad-hoc release note exists (`docs/release.md:122`).

5. **The checksum asset and how the tap job consumes it.** `release.yml:96-99` writes `cheapshot-${TAG}-macos.zip.sha256`; `release.yml:131` downloads it from the release. The runbook names the `.sha256` asset in step 3 (`docs/release.md:31`) but not this download path.

6. **The tap job's guard, no-op and bot commit.** `release.yml:144-145` fails when the tap's current version cannot be read; `release.yml:163-165` fails on a downgrade; `release.yml:168` exits 0 when the tap already matches; `release.yml:170-173` commits as `github-actions[bot]` and pushes `HEAD:main`. Runbook step 3 (`docs/release.md:31`) covers the render, the downgrade refusal and the unreadable-version failure ("past a tap version it cannot read"), but not the no-op exit or the bot commit.

7. **OIDC trusted publishing and its permissions.** `npm-publish.yml:4-7` says no npm token is stored and npm checks the workflow; `npm-publish.yml:12-14` sets `id-token: write` and `contents: read`. The runbook's mcp order (`docs/release.md:33-40`) never mentions the OIDC setup or that no token exists.

8. **The node and npm toolchain.** `npm-publish.yml:25-29` uses node 24 with `registry-url` and no cache; `npm-publish.yml:31-34` installs npm 11.5.1 or later. The runbook's mcp order (`docs/release.md:33-40`) mentions neither.

9. **The check-mcp.sh gate.** `npm-publish.yml:41-44` runs `../scripts/check-mcp.sh`; `scripts/check-mcp.sh:1-17` runs npm ci, npm test, a shebang check and a pack-content check. Runbook step 2 (`docs/release.md:38`) only says the workflow "builds that commit".

10. **The public access flag.** `npm-publish.yml:47` publishes with `--provenance --access public`; the runbook says "publishes with provenance" (`docs/release.md:38`) but not the access flag.

11. **The hosted runner requirement.** `npm-publish.yml:18` requires `ubuntu-latest` because provenance needs a GitHub-hosted runner; the runbook's mcp order (`docs/release.md:33-40`) does not mention the runner.

## Follow-ups

1. **Fix step 8's rc dry run.** Expect the tap job to be skipped for an rc tag (`docs/release.md:99`; `release.yml:121`) and drop the tap-log and brew-install checks and the tap revert in the rollback (`docs/release.md:103`, `docs/release.md:105`, `docs/release.md:109`), or run the dry run with a final tag that does exercise the tap.
2. **Replace the `Skipping:` check** with a check of the tap job's exit status and the formula's `url` and `sha256` (`docs/release.md:103`; `release.yml:142-165`).
3. **Annotate or drop the 0.0.0 seed rationale** in step 6.2 (`docs/release.md:86`; `release.yml:112-118`, `release.yml:163-165`).
4. **Put the version bump in the binary order.** `docs/release.md:29` should name `cheapshotBaseVersion` and `testVersionConstant` (`Sources/CheapshotCore/Version.swift:8`; `Tests/CheapshotCoreTests/VersionTests.swift:8`), and `release.yml:41` or a CI check should compare `./cheapshot --version` to the tag.
5. **Update the mcp order** to name check-mcp.sh (`npm-publish.yml:41-44`), npm 11.5.1 or later (`npm-publish.yml:31-34`), node 24 (`npm-publish.yml:25-29`), OIDC with no stored token (`npm-publish.yml:4-7`, `npm-publish.yml:12-14`), `--access public` (`npm-publish.yml:47`) and the hosted runner (`npm-publish.yml:18`).
6. **Archive steps 0-9** as the v0.5.0 first-release setup (`docs/release.md:7`, `docs/release.md:42-113`), keeping only what the workflows still consume: the six Apple secrets probed at `release.yml:27` and the tap token read at `release.yml:139`. Note that `scripts/check-phase2.sh:13` still greps `docs/release.md` for `git tag v0.5.0 && git push origin v0.5.0` (`docs/release.md:113`), so removing that line breaks the precondition check.
7. **Document the probe job and build gate** in the binary order (`docs/release.md:27-31`; `release.yml:19-32`, `release.yml:41`), and the release-note text and release flags (`release.yml:77`, `release.yml:87-94`, `release.yml:108-110`).
