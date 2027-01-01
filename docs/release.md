# Release runbook

Everything below is a hand step for Ryan unless marked AGENT. Do them in order. Nothing in this repo pushes or tags on its own. Once Ryan pushes a tag, a workflow finishes the release with no further hand step: a `v*` tag runs `release.yml` (the GitHub Release and the tap commit), and an `mcp-v*` tag runs `npm-publish.yml` (the npm publish). A push to main that touches `site/**` also redeploys the docs site through `pages.yml`.

## Status: v0.5.0 shipped 2026-11-04

This file is now the record of how v0.5.0 went out. The steps below stay as written.

- Release: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.5.0 , tagged at `bff1aa2`, signed with Developer ID, and past the workflow's notarization check.
- Tap: https://github.com/all-caps-dev/homebrew-tap/blob/88618de86821bcb3ebc2c27769269b63591e5241/Formula/cheapshot.rb points at v0.5.0 with a real `sha256`. `brew install all-caps-dev/tap/cheapshot` was tested on the mini only, not on a second Mac.
- Token: `COMMITTER_TOKEN` is set and expires 2027-04-01. The tap job cannot bump the formula after that until the token is replaced.
- Tap job 403: `Resource not accessible by personal access token` means the token does not cover `homebrew-tap`. Fix its repository access at https://github.com/settings/personal-access-tokens , then run `gh run rerun <run-id> --failed`. Saving the edit keeps the token value, so the secret and the tag stay as they are.

## v0.6.0 shipped 2026-11-26

- Release: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.6.0 , tagged at `1c0876a` (PR #20). The release workflow passed in 2m21s.
- Tap: https://github.com/all-caps-dev/homebrew-tap/blob/09351220979ca2819ff7b32e7cfc2f6af7c98a8e/Formula/cheapshot.rb points at v0.6.0 with a real `sha256`, written by the tap job.

## v0.6.5 shipped 2026-11-29

Ryan, 2026-11-28: "i want to use smaller bumps. 0.6.5". It was prepared as 0.6.1 and shipped as 0.6.5; there is no v0.6.1 tag. The hook's mask gate checks for 0.6.1 or later, which 0.6.5 passes.

- Release: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.6.5 , annotated tag at `f8f2928` (#70 dated the CHANGELOG on top of #57 and #62). The release workflow passed: https://github.com/all-caps-dev/cheapshot/actions/runs/46225009186
- Tap: https://github.com/all-caps-dev/homebrew-tap/blob/f53ef754de3d11e7dafa9e00cb681adaeaf5c412/Formula/cheapshot.rb points at v0.6.5 with the real `sha256`, written by the tap job (tap commit `f53ef75`).
- cheapshot-mcp 0.1.4 and plugin 0.1.4 went out after the binary, in one PR, in the order below. Plugin 0.1.4 delivers the hook and skill changes made after 0.1.3 (#42, #56, #61, #68) to users with a cached 0.1.3: Claude Code caches plugins by version.

## v0.6.6 shipped 2026-11-30

- Release: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.6.6 , annotated tag at `16a59977` (#94 dated the CHANGELOG and marked the release a beta).
- Tap: the tap job renders the whole formula from `packaging/homebrew/cheapshot.rb` on every final `v*` tag (not a prerelease), so v0.6.6 was the first release to carry `depends_on "jq"`; the job fails instead of moving the tap down or past a version it cannot read.
- Ships with plugin 0.1.5 (the hook gained `--session` and the Vision timeout message); cheapshot-mcp stays at 0.1.4.

## v0.7.0 shipped 2026-12-08

- Release: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.7.0 , annotated tag at `14aabec8` (#240 dated the CHANGELOG).
- Order (CHE-328): cheapshot-mcp 0.1.5 was tagged and published first (`mcp-v0.1.5`), then the binary was tagged, and only then plugin 0.1.6 merged on main. Plugin 0.1.6 brings the 30 s hook, which refuses cold reads from 0.6.6 because that binary has no `cheapshot warm`, so keep the gap from the plugin merge to the Homebrew formula short.
- Tap: the tap job renders the formula from `packaging/homebrew/cheapshot.rb` on the `v*` tag, as for v0.6.6.

## cheapshot-mcp 0.1.6 and plugin 0.1.7 shipped 2026-12-10

- One PR ([#275](https://github.com/all-caps-dev/cheapshot/pull/275)), in the order below: `mcp-v0.1.6` tagged on its head `06ff4afa`, npm-publish.yml green, `npm view cheapshot-mcp version` 0.1.6, then squash-merged as `7302782`. No binary release.
- cheapshot-mcp 0.1.6 adds the MCP tool annotations and `instructions`. Plugin 0.1.7 brings the 0.1.6 pin, the warm-hook retry (CHE-364, [#272](https://github.com/all-caps-dev/cheapshot/pull/272)) and the skill changes from [#256](https://github.com/all-caps-dev/cheapshot/pull/256) to installs that cached plugin 0.1.6.

## Binary release order (every v* tag)

First release under the name cheapturn: people on 0.7.3 update the program first, then the plugins, because the new plugins tell them to run `cheapturn`, a command 0.7.3 does not have. The order on our side: rename the GitHub repository to cheapturn (the formula's download address needs it), publish `cheapturn-mcp` to npm by hand, merge the release PR, then tag main's merge commit straight away. Until the tap has the new formula, a person who updates the plugins early still gets text with secrets redacted; only the `cheapturn` commands in the messages are missing.

The next paragraph is about people coming from a plugin older than 0.1.9.

First release with CHE-798 (the grants folder, PR #327): the plugin version bump that carries the new Read hook merges on main before the `v*` tag, the reverse of v0.7.0's order. A plugin older than that still honours `$TMPDIR/cheapshot-allow`, which a sandboxed agent can write, and with the new binary it finds none of the user's own entries. In the other order, a new hook with the old binary ignores `$TMPDIR` and tells the user to update the binary, which fails closed.

1. On main, set `cheapshotBaseVersion` in `Sources/CheapshotCore/Version.swift` to X.Y.Z and the expected value in `testVersionConstant` (`Tests/CheapshotCoreTests/VersionTests.swift`) to the same number, and merge that (#93 for 0.6.6, #232 for 0.7.0). Then change `## X.Y.Z (unreleased)` in `CHANGELOG.md` to the UTC date the tag will carry, in a one-line PR, and merge it (#94, #240). The release workflow builds whatever `cheapshotBaseVersion` holds; an early step fails a final tag that names another number (`release.yml`, "Check the tag against cheapshotBaseVersion"), but nothing checks the CHANGELOG date against the tag, so both must be on main before the tag, and the tag must carry the same UTC day. The CHANGELOG date may also ride in the version PR when that PR merges on the tag's UTC day (0.7.2).
2. Tag the merge commit: `git tag -a vX.Y.Z -m "cheapturn X.Y.Z" && git push origin vX.Y.Z`.
3. The workflow builds with `make build check`; signing and notarization run only when the six Apple secrets are set, and the tap job only when `COMMITTER_TOKEN` is set. Verify: https://github.com/all-caps-dev/cheapturn/actions/workflows/release.yml goes green; the release has `cheapturn-vX.Y.Z-macos.zip` and its `.sha256`; https://github.com/all-caps-dev/homebrew-tap/blob/main/Formula/cheapturn.rb points at vX.Y.Z with a real `sha256` and matches `scripts/render-formula.sh vX.Y.Z <sha256>` (the tap job writes the whole formula from `packaging/homebrew/cheapturn.rb` since v0.6.6, and fails rather than move the tap to a lower version or past a tap version it cannot read); a prerelease tag such as vX.Y.Z-rc1 gets a GitHub release but never touches the tap, so brew users only ever get final versions; `brew update && brew upgrade all-caps-dev/tap/cheapturn && cheapturn --version` reports X.Y.Z.

## cheapturn-mcp release order (every mcp-v* tag)

`scripts/check-plugin.sh`, `scripts/check-antigravity-plugin.sh` and `scripts/check-codex-plugin.sh` (CI) require `plugin/.mcp.json`, `agy-plugin/mcp_config.json` and `codex-plugin/mcp.json` to pin exactly the version in `mcp/package.json`, and a pin to a version npm does not have yet breaks the plugin's MCP server. So the bump and the pin cannot land on main separately, and neither can land before npm has the version. Used for 0.1.4 (Ryan's pick, 2026-11-29: "Tag the PR head, merge after npm"):

1. One PR moves together: `mcp/package.json` and `mcp/package-lock.json`, the pins in `plugin/.mcp.json`, `agy-plugin/mcp_config.json`, `codex-plugin/mcp.json` and `install/AGENT-INSTALL.md` (`scripts/check-plugin.sh` checks that one too), the plugin version in `plugin/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` (always: Claude Code caches plugins by version, so a moved pin under an unchanged plugin version never reaches installs that cached it; `scripts/check-plugin-pin-bump.sh` fails CI when `plugin/.mcp.json` changes without that bump, CHE-736), and the `cheapturn-mcp@X.Y.Z` snippets in `mcp/README.md`, `site/src/content/docs/mcp.md` and `site/src/content/docs/codex.md` (`scripts/check-codex-doc.sh` fails until the TOML blocks in the last two match `mcp/package.json`; it does not read the other snippets).
2. When CI is green on the PR head, check the branch still sits on the current main (`git fetch && git merge-base --is-ancestor origin/main <head sha>`; if not, rebase and wait for CI again), then tag that head commit, not main: `git tag -a mcp-vX.Y.Z -m "cheapturn-mcp X.Y.Z" <head sha> && git push origin mcp-vX.Y.Z`. `npm-publish.yml` checks that the tag matches `mcp/package.json`, runs `scripts/check-mcp.sh` (npm ci, npm test and a pack-content check), and publishes that commit with provenance and public access through OIDC trusted publishing, with no stored npm token. It needs npm 11.5.1 or later on a GitHub-hosted runner.
3. Verify: https://github.com/all-caps-dev/cheapturn/actions/workflows/npm-publish.yml goes green and `npm view cheapturn-mcp version` prints X.Y.Z.
4. Only then squash-merge the PR with `--match-head-commit <head sha>`. That flag guards the PR head, not the base, so first check again that `origin/main` has not moved past the branch's base (the same `merge-base --is-ancestor` check). If it has and `git diff <tag> origin/main -- mcp/` is not empty, npm's X.Y.Z would differ from main's source: stop, rebase and release a new version instead. After that fetch, also run `scripts/check-plugin-pin-bump.sh` on the PR head: CI does not rerun when main moves, so a plugin bump that landed meanwhile could leave this PR's version already taken. When the base has not moved, the tag points at the branch commit and main gets a squash commit with the same tree. Do not push to the PR between the tag and the merge.

Steps 0 to 9 are how v0.5.0, the first release, went out. They are kept as written, when the product was called cheapshot.

## 0. Preconditions (AGENT, done in Phase 2)
- `scripts/check-phase2.sh` (since removed) prints `ok: phase 2` on a clean main.
- `main` is ahead of `origin/main` by the Phase 1 and Phase 2 commits, unpushed.
- The commits after `f352db5` were made unsigned. Re-sign them before step 1, on the mini with 1Password unlocked: `git rebase --exec 'git commit --amend --no-edit -S' f352db5`. Verify: `git log --show-signature f352db5..HEAD` shows a good signature on every commit. That local check only proves the commits were signed with the Agentic Vault key in 1Password; GitHub labels them Verified only if that key's public half is registered as a signing key on the all-caps-dev account at https://github.com/settings/keys .

## 0.5. Turn Pages on before the first push (RYAN, 1 minute)
One click: https://github.com/all-caps-dev/cheapshot/settings/pages > Build and deployment > Source: GitHub Actions. It has to happen before step 1, because the first push touches `site/**`, which fires pages.yml, and the deploy job goes red if the source is still Pages' default.

## 1. Push main (RYAN, 1 minute)
`git push origin main`. Verify: https://github.com/all-caps-dev/cheapshot/actions shows the CI workflow green.

## 2. Apple Developer Program for the LLC (RYAN, up to a week of waiting)
1. D-U-N-S lookup or request for `ALL CAPS RESEARCH & DESIGN LLC` at the LLC's registered address from the Articles of Organization: https://developer.apple.com/enroll/duns-lookup/
2. Enroll as an organization with the LLC Apple Account: https://developer.apple.com/programs/enroll/ ($99/yr). Legal name must match the Articles exactly.
3. Verify: https://developer.apple.com/account shows the team with a Team ID.

## 3. Developer ID Application certificate (RYAN, 10 minutes)
1. On the mini, Keychain Access > Certificate Assistant > Request a Certificate From a Certificate Authority, saved to disk.
2. https://developer.apple.com/account/resources/certificates/add > Developer ID Application > upload the request > download the .cer > double-click to install.
3. Verify: `security find-identity -v -p codesigning` lists `Developer ID Application: ALL CAPS RESEARCH & DESIGN LLC (TEAMID)`.
4. Export: Keychain Access > My Certificates > right-click the certificate > Export as .p12 with a password. Keep the password for step 5.

## 4. App Store Connect API key for notarization (RYAN, 5 minutes)
Substitute the bracketed values before pasting.
1. https://appstoreconnect.apple.com/access/integrations/api > Generate API Key, name `cheapshot-notary`, access Developer.
2. Download the `.p8` once (it cannot be downloaded again). Note the Key ID and the Issuer ID shown on that page.
3. Verify locally: `xcrun notarytool history --key 'AuthKey_<KEYID>.p8' --key-id '<KEYID>' --issuer '<ISSUER>'` returns without an auth error.

## 5. Repository secrets (RYAN, 5 minutes; paste values, never into chat)
`KEYCHAIN_PASSWORD` is a throwaway. It only unlocks the temporary keychain the release job builds and deletes on that runner, so a fresh random string is correct and it never needs to be written down or reused.

The certificate and the key go in by pipe, not by `-b`, so neither ever lands in shell history or in the argv of a running process. Run from the folder holding the .p12 and .p8:
```sh
base64 -i cheapshot-devid.p12 | gh secret set BUILD_CERTIFICATE_BASE64 -R all-caps-dev/cheapshot
gh secret set P12_PASSWORD -R all-caps-dev/cheapshot
gh secret set KEYCHAIN_PASSWORD -R all-caps-dev/cheapshot -b "$(openssl rand -hex 16)"
base64 -i 'AuthKey_<KEYID>.p8' | gh secret set ASC_KEY_BASE64 -R all-caps-dev/cheapshot
gh secret set ASC_KEY_ID -R all-caps-dev/cheapshot -b "<KEYID>"
gh secret set ASC_ISSUER -R all-caps-dev/cheapshot -b "<ISSUER>"
```
Verify: `gh secret list -R all-caps-dev/cheapshot` shows six names.

## 6. Tap repo and committer token (RYAN, 10 minutes)
1. `gh` must be signed in as `all-caps-dev`, not a personal account. Confirm with `gh auth status` first, then clone the tap beside this checkout, not inside it: `(cd .. && gh repo create all-caps-dev/homebrew-tap --public --description "Homebrew tap for cheapshot" --clone)`. The clone lands at `../homebrew-tap`, so it never shows up as an untracked folder in the cheapshot working tree.
2. Seed the tap with a version the bump action sorts below any release candidate: `mkdir -p ../homebrew-tap/Formula && sed 's/v0\.5\.0/v0.0.0/g' packaging/homebrew/cheapshot.rb > ../homebrew-tap/Formula/cheapshot.rb && (cd ../homebrew-tap && git add Formula && git commit -m "cheapshot seed formula" && git push)`. The `0.0.0` matters: mislav/bump-homebrew-formula-action refuses a bump it sorts as a downgrade, and it reports that refusal as a green `Skipping:` warning rather than a failure, so a formula already reading `v0.5.0` would silently never be bumped by the `v0.5.0-rc1` tag in step 8.
3. Fine-grained PAT for the bump step, in a browser signed in as `all-caps-dev`: https://github.com/settings/personal-access-tokens/new , resource owner all-caps-dev, repository access only `homebrew-tap`, permissions Contents: read and write, Metadata: read. Expiry one year.
4. `gh secret set COMMITTER_TOKEN -R all-caps-dev/cheapshot` and paste the token.

Verify: `gh secret list -R all-caps-dev/cheapshot` shows seven names.

## 7. GitHub Pages (RYAN, 2 minutes)
Source was set in step 0.5. https://github.com/all-caps-dev/cheapshot/actions/workflows/pages.yml > Run workflow. Verify: https://all-caps-dev.github.io/cheapshot/ loads, the sidebar has Install through Credits, and Tab from the top of the page reaches the "Skip to content" link first.

## 8. Dry run with a release candidate (RYAN, 15 minutes)
```sh
git tag v0.5.0-rc1 && git push origin v0.5.0-rc1
```
Watch https://github.com/all-caps-dev/cheapshot/actions/workflows/release.yml . Expected: the release job signs, notarizes, and publishes https://github.com/all-caps-dev/cheapshot/releases/tag/v0.5.0-rc1 ; the tap job bumps the seeded `0.0.0` formula to `v0.5.0-rc1` and commits that to homebrew-tap.

Verify, in this order:
1. The release job log shows `"status" : "Accepted"` in the notarytool output. Anything else, including `Invalid`, fails the job on purpose.
2. The tap job log does not contain `Skipping:`. That word means the action sorted the tag below the version already in the formula and exited green without committing, which leaves the tap stale and makes the `brew install` below 404.
3. Download the asset and check the archive shape: `unzip -l cheapshot-v0.5.0-rc1-macos.zip` lists exactly one entry, `cheapshot`, at the archive root. A nested folder or a second file means the packaging step regressed and Homebrew will install the wrong path.
4. On a second Mac or a fresh user: `brew install all-caps-dev/tap/cheapshot && cheapshot --version`.

If notarization comes back anything other than Accepted, run `xcrun notarytool log '<submission-id>' --key 'AuthKey_<KEYID>.p8' --key-id '<KEYID>' --issuer '<ISSUER>'` locally to read the rejection; the submission id is in the job log.

If anything fails, fix the workflow here, delete the rc release and tag (`gh release delete v0.5.0-rc1 -y && git push --delete origin v0.5.0-rc1 && git tag -d v0.5.0-rc1`), and revert the tap commit (`cd ../homebrew-tap && git revert --no-edit HEAD && git push`), then repeat.

## 9. Version and tag (AGENT then RYAN)
1. AGENT: set `cheapshotVersion` to `0.5.0`, update `testVersionConstant`, `swift test`, commit `version: 0.5.0`. (The version string is `0.5.0-dev` until this step by spec.)
2. RYAN: `git push origin main && git tag v0.5.0 && git push origin v0.5.0`. Verify: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.5.0 has `cheapshot-v0.5.0-macos.zip`, and https://github.com/all-caps-dev/homebrew-tap/blob/88618de86821bcb3ebc2c27769269b63591e5241/Formula/cheapshot.rb has `url` pointing at v0.5.0 with a real `sha256`. Then `brew upgrade cheapshot` on the test Mac reports 0.5.0.

## Signing a local build (RYAN once, then AGENT)

CI signs and notarizes tagged releases (`release.yml`). A build made on a Mac is signed with `make sign` (`scripts/sign-local.sh`): the same `codesign --force --timestamp --options runtime` against `Developer ID Application: ALL CAPS RESEARCH & DESIGN LLC (Z5SN8ZFB73)`, then `codesign --verify --strict`. Without that identity in a keychain it ad-hoc signs and prints one line saying so.

1. RYAN: put the identity in the login keychain by importing the step 3 `.p12`, or with Xcode > Settings > Accounts > the LLC team > Manage Certificates. Verify: `security find-identity -v -p codesigning` lists the identity.
2. RYAN, only for notarizing: `xcrun notarytool store-credentials cheapshot-notary` with the step 4 key. The profile lives in the keychain; nothing is passed on argv or kept in this repo.
3. `make sign`, or `make sign NOTARY_PROFILE=cheapshot-notary`. A bare binary cannot be stapled; Gatekeeper finds the ticket online.

## Open decision carried
Bundle id hyphen (dev.all-caps.cheapshot vs dev.allcaps.cheapshot) is not needed for the CLI; decide it when the app's App ID is created in Phase 4.

## Unsigned tap path (Ryan chose this 2026-10-29)

Superseded: the six Apple secrets were set on 2026-10-29, and v0.5.0 shipped signed. Kept as the fallback if the secrets are ever removed.

Steps 2 to 5 wait on the Apple Developer Program, which can take a week. `release.yml` no longer needs them: when the six Apple secrets are absent it zips the linker's ad-hoc signed binary and publishes it, and the release note says so. Homebrew downloads are never quarantined, so `brew install all-caps-dev/tap/cheapturn` works with that zip; a raw download of the zip is blocked by Gatekeeper, which the note also says. When the secrets arrive, the next tag signs and notarizes with no workflow change.

The tap bump likewise runs only when `COMMITTER_TOKEN` is set. Without it, write the formula by hand after the release job finishes: copy `packaging/homebrew/cheapturn.rb` into the tap's `Formula/`, remove `Formula/cheapshot.rb` if it is still there, put `{"cheapshot": "cheapturn"}` in `formula_renames.json` at the tap's root, set `url` to the asset and `sha256` from the `.sha256` file on the release, commit, push.

Order for v0.5.0 on this path: step 6.1 (create the tap) and 6.2 (seed it), optionally 6.3 and 6.4 (the token), then step 9 (version and tag), then `brew install all-caps-dev/tap/cheapshot && cheapshot --version` on a second Mac.
