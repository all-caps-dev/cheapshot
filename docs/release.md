# Release runbook

Everything below is a hand step for Ryan unless marked AGENT. Do them in order. Nothing in this repo pushes, tags, or creates remote things on its own.

## Status: v0.5.0 shipped 2026-11-04

This file is now the record of how v0.5.0 went out. The steps below stay as written.

- Release: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.5.0 , tagged at `bff1aa2`, signed with Developer ID, and past the workflow's notarization check.
- Tap: https://github.com/all-caps-dev/homebrew-tap/blob/main/Formula/cheapshot.rb points at v0.5.0 with a real `sha256`. `brew install all-caps-dev/tap/cheapshot` was tested on the mini only, not on a second Mac.
- Token: `COMMITTER_TOKEN` is set and expires 2027-04-01. The tap job cannot bump the formula after that until the token is replaced.
- Tap job 403: `Resource not accessible by personal access token` means the token does not cover `homebrew-tap`. Fix its repository access at https://github.com/settings/personal-access-tokens , then run `gh run rerun <run-id> --failed`. Saving the edit keeps the token value, so the secret and the tag stay as they are.

## v0.6.0 shipped 2026-11-26

- Release: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.6.0 , tagged at `1c0876a` (PR #20). The release workflow passed in 2m21s.
- Tap: https://github.com/all-caps-dev/homebrew-tap/blob/main/Formula/cheapshot.rb points at v0.6.0 with a real `sha256`, written by the tap job.

## Next: v0.6.5

> **Do not skip step 7.** The plugin is still 0.1.3, but #42 (hook passes `--all-rules`), #56 (CHE-134), #61 and #68 (CHE-144: a timed-out read is asked about, not sent as pixels) changed its hook and skill after #43 set that number. Claude Code caches plugins by version, so a user who installed 0.1.3 earlier keeps the older hook until the plugin becomes 0.1.4. Step 7 bumps `plugin/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` to 0.1.4 in the same PR that moves the cheapshot-mcp pin; that PR is what delivers these hook fixes to cached plugin users.

Ryan, 2026-11-28: "i want to use smaller bumps. 0.6.5". This release was prepared as 0.6.1 and ships as 0.6.5; there is no v0.6.1 tag. The hook's mask gate still checks for 0.6.1 or later, which 0.6.5 passes.

Same path as v0.6.0: no rc, no setup. The release branch (`release/v0.6.1`, #31) set `Version.swift` to `0.6.1` (#57 moves it to `0.6.5`), adds the `CHANGELOG.md` entry, bumps the plugin to 0.1.2 in `plugin/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`, and points `packaging/homebrew/cheapshot.rb` and `scripts/check-formula.sh` at v0.6.5. The formula copy here keeps the placeholder hash; the tap job writes the real `url` and `sha256` into the tap.

Merging the branch ships plugin 0.1.2 at once: the marketplace reads `./plugin` from main, so plugin users get the new hook before the tag. The hook runs with the v0.6.0 binary, but that pairing is not safe: when a screenshot reads blank, the 0.1.2 hook denies the Read and names `cheapshot mask` to the user, and a v0.6.0 `mask` has no blank-read gate (added in #29, CHE-24), so on that same blank read it writes a copy that is the unmasked original and allows it for Read. Ryan chose on 2026-11-28 to merge now and hold the tag until the redaction-gap fixes land, so this window runs from the merge until users have a v0.6.5 binary. The 0.6.5 Security section in `CHANGELOG.md` carries the upgrade warning. Plugin 0.1.3 closes the gap in the hook and the plugin skill: the hook names `cheapshot mask` only when the binary's `--json` `version` is 0.6.1 or later, and otherwise tells the user to upgrade first (unknown counts as old); the skill tells the model to run mask only when the hook named it. The hook also refuses a mask allow entry when `cheapshot --version` is below 0.6.1, so, while the hook's own `cheapshot` is below 0.6.1, a mask run anyway cannot get its copy read.

1. RYAN: merge the release PR.
2. AGENT: on main, change `## 0.6.5 (unreleased)` in `CHANGELOG.md` to the UTC date the tag will carry, in a one-line PR (or fold it into the release PR just before merge).
3. RYAN: tag from main: `git tag v0.6.5 && git push origin v0.6.5`.
4. Verify: https://github.com/all-caps-dev/cheapshot/actions/workflows/release.yml goes green; https://github.com/all-caps-dev/cheapshot/releases/tag/v0.6.5 has `cheapshot-v0.6.5-macos.zip` and its `.sha256`; https://github.com/all-caps-dev/homebrew-tap/blob/main/Formula/cheapshot.rb points at v0.6.5 with a real `sha256` and the tap job log has no `Skipping:`; `brew upgrade cheapshot && cheapshot --version` reports 0.6.5.

cheapshot-mcp changed in #42 (it passes `--all-rules` on every read), but `mcp/package.json` and the plugin's pin in `plugin/.mcp.json` are still 0.1.3, the version already on npm. Ryan chose to bump both at release time. In this order:

5. RYAN: bump `mcp/package.json` to `0.1.4` in a one-line PR and merge it.
6. RYAN: tag from main: `git tag mcp-v0.1.4 && git push origin mcp-v0.1.4`. Verify: https://github.com/all-caps-dev/cheapshot/actions/workflows/npm-publish.yml goes green and https://www.npmjs.com/package/cheapshot-mcp shows 0.1.4 with provenance.
7. RYAN: only then, in one PR: move the pin in `plugin/.mcp.json` to `cheapshot-mcp@0.1.4` and bump the plugin to 0.1.4 in both `plugin/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` (the bump is what makes cached 0.1.3 installs pick up the hook from #42, #56, #61 and #68). A pin to a version npm does not have yet breaks the plugin's MCP server.

Until step 7 lands, plugin users run cheapshot-mcp 0.1.3, which does not pass `--all-rules`: a preset or switch in `rules.json` then thins out what an agent sees through the MCP tools. A cached plugin 0.1.3 can also still run a hook from before #42 and #68, which does not pass `--all-rules` either, can send a timed-out PDF or slow image to the model as pixels, and can pass a PDF as pixels when it cannot make its temp file while `CHEAPSHOT_RULES` is set (CHE-134, #56).

## 0. Preconditions (AGENT, done in Phase 2)
- `scripts/check-phase2.sh` prints `ok: phase 2` on a clean main.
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
2. RYAN: `git push origin main && git tag v0.5.0 && git push origin v0.5.0`. Verify: https://github.com/all-caps-dev/cheapshot/releases/tag/v0.5.0 has `cheapshot-v0.5.0-macos.zip`, and https://github.com/all-caps-dev/homebrew-tap/blob/main/Formula/cheapshot.rb has `url` pointing at v0.5.0 with a real `sha256`. Then `brew upgrade cheapshot` on the test Mac reports 0.5.0.

## Open decision carried
Bundle id hyphen (dev.all-caps.cheapshot vs dev.allcaps.cheapshot) is not needed for the CLI; decide it when the app's App ID is created in Phase 4.

## Unsigned tap path (Ryan chose this 2026-10-29)

Superseded: the six Apple secrets were set on 2026-10-29, and v0.5.0 shipped signed. Kept as the fallback if the secrets are ever removed.

Steps 2 to 5 wait on the Apple Developer Program, which can take a week. `release.yml` no longer needs them: when the six Apple secrets are absent it zips the linker's ad-hoc signed binary and publishes it, and the release note says so. Homebrew downloads are never quarantined, so `brew install all-caps-dev/tap/cheapshot` works with that zip; a raw download of the zip is blocked by Gatekeeper, which the note also says. When the secrets arrive, the next tag signs and notarizes with no workflow change.

The tap bump likewise runs only when `COMMITTER_TOKEN` is set. Without it, write the formula by hand after the release job finishes: copy `packaging/homebrew/cheapshot.rb` into the tap's `Formula/`, set `url` to the asset and `sha256` from the `.sha256` file on the release, commit, push.

Order for v0.5.0 on this path: step 6.1 (create the tap) and 6.2 (seed it), optionally 6.3 and 6.4 (the token), then step 9 (version and tag), then `brew install all-caps-dev/tap/cheapshot && cheapshot --version` on a second Mac.
