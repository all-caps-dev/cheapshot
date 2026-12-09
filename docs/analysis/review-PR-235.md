# Review: PR #235 (81e0e645): make sign signs local builds with the LLC Developer ID

Advisory review of merged PR #235, squash commit 81e0e645 on main. Read only; no source file
was changed. Every line number below is as it reads in the current tree, origin/main 8146e124.
`scripts/sign-local.sh`, `Makefile`, `docs/release.md`, `site/src/content/docs/install.md` and
the workflows are unchanged since the merge, so those numbers match 81e0e645 too; only
`CHANGELOG.md` moved, where #241 added an entry above this one (`make sign` is :9 at the
merge, :10 now). The review weighs the shell script, the make target, the docs and the
changelog entry as shipped.

## Summary

The commit adds `scripts/sign-local.sh` (90 lines) and a `sign` target in the Makefile
(Makefile:45-50) that builds and checks the universal binary, then signs `./cheapshot` with
the LLC Developer ID Application certificate when it is in a keychain
(scripts/sign-local.sh:65), and ad-hoc signs it with a one-line notice when it is not
(scripts/sign-local.sh:71-76). An optional notarytool keychain profile
(`NOTARY_PROFILE=<name>`) submits the signed binary for notarization and fails unless Apple
returns Accepted (scripts/sign-local.sh:79-90). The certificate name is hardcoded to the LLC
team as a default (scripts/sign-local.sh:22) and can be overridden with
`CHEAPSHOT_SIGN_IDENTITY`, which accepts the full name or its SHA-1 and hard-fails when set
but missing (scripts/sign-local.sh:68-70) or present but invalid (scripts/sign-local.sh:60-63).
The docs site (site/src/content/docs/install.md:59-68), the release runbook
(docs/release.md:115-121) and the changelog under 0.7.1 unreleased (CHANGELOG.md:5, 7, 10)
describe the target.

The change meets its goal. It mirrors the CI signing flags (.github/workflows/release.yml:68) with a stricter
local verification (scripts/sign-local.sh:66 uses `--strict`, release.yml:69 does not), it
keeps secrets off argv by using a keychain profile (scripts/sign-local.sh:86-87), and its
fail-closed branches cover the cases the two review rounds raised: an invalid identity stops
instead of falling back to ad-hoc (scripts/sign-local.sh:60-63), an explicitly named but
missing identity stops (scripts/sign-local.sh:68-70), and notarization of an ad-hoc build is
refused (scripts/sign-local.sh:72). The risks below are about the environment the script
assumes, the install path that silently drops the signature, and the absence of any automated
test.

## What changed

1. `scripts/sign-local.sh`, new and executable (mode 100755). It parses
   `--notarize <profile>` and an optional binary path, rejecting an option-looking profile
   value (scripts/sign-local.sh:27-31), unknown options (scripts/sign-local.sh:34-35) and
   more than one positional argument (scripts/sign-local.sh:40), then defaults the binary to
   `./cheapshot` (scripts/sign-local.sh:41), refuses a missing file
   (scripts/sign-local.sh:42) and a symlink (scripts/sign-local.sh:43). Under `set -eu`
   (scripts/sign-local.sh:20) it looks up valid codesigning identities
   (scripts/sign-local.sh:55), signs by SHA-1 rather than by name so two same-named
   certificates cannot be ambiguous (scripts/sign-local.sh:51-54, :65), verifies strictly
   (scripts/sign-local.sh:66), and only then notarizes. The notary path makes a temp dir with
   a guarded cleanup trap (scripts/sign-local.sh:81-82), zips with the same `ditto -c -k
   --norsrc` as CI (scripts/sign-local.sh:84, release.yml:70), submits with `--wait
   --timeout 30m --output-format json` (scripts/sign-local.sh:86-87) and decides on the
   status line rather than notarytool's exit code (scripts/sign-local.sh:85, :89), as
   release.yml:76 does.
2. `Makefile`: `sign` joins `.PHONY` (Makefile:6), `NOTARY_PROFILE` defaults to empty
   (Makefile:12-13), and the target depends on `build check` (Makefile:47) so it always signs
   a fresh universal, stamped binary. The recipe quotes the profile through make's `subst`
   and passes it only when non-empty (Makefile:48-49), then smoke-runs the signed binary
   (Makefile:50). The default goal is unchanged, so a bare `make` still leaves an unsigned
   binary (Makefile:15).
3. `CHANGELOG.md`: a new `## 0.7.1 (unreleased)` section (CHANGELOG.md:5) with one Changed
   entry (CHANGELOG.md:10), placed above the already released 0.7.0 (CHANGELOG.md:12) so the
   entry does not claim a shipped version.
4. `docs/release.md`: a new "Signing a local build" section (docs/release.md:115-121) that
   states the CI parity, names the LLC identity, gives the keychain import and
   `store-credentials` steps (docs/release.md:119-120), and repeats the no-stapling limit for
   a bare binary (docs/release.md:121).
5. `site/src/content/docs/install.md`: a paragraph after the build-from-source block
   (site/src/content/docs/install.md:59-68) that names the ad-hoc fallback, the hard stop on
   an invalid identity (:62-63), the notary profile (:63-65), the `sudo install` advice
   because `make install` rebuilds (:65-67) and the `CHEAPSHOT_SIGN_IDENTITY` override
   (:67-68).

No source file, test, Package.swift, Exports.swift or project.pbxproj changed.

## Risks

1. Network dependency on the Developer ID path. `codesign --timestamp`
   (scripts/sign-local.sh:65) asks Apple's timestamp server for a secure timestamp, so
   `make sign` fails offline or behind a blocking proxy even though the identity is valid in
   the keychain. The failure is a raw codesign error under `set -eu`, and neither the docs
   site (site/src/content/docs/install.md:59-68) nor the runbook (docs/release.md:117) says
   the target needs the network. The ad-hoc path (scripts/sign-local.sh:73) has no such
   dependency, so the same command works in one place and not the other, which is a confusing
   split for a contributor.
2. `make install` drops the signature. The install target depends on `build check`
   (Makefile:55) and copies `./cheapshot` (Makefile:57), and `build` is phony (Makefile:6)
   and rewrites the binary (Makefile:33), so `make sign && sudo make install` ends with an
   unsigned binary at `/usr/local/bin`. install.md:65-67 tells the reader to use `sudo
   install -m 755` instead, so the docs are correct, but the Makefile offers no guard and the
   more natural target is the one that loses the work.
3. The invalid-identity stop is documented on the install page but not in the runbook.
   docs/release.md:117 says only "without that identity ... it ad-hoc signs and prints one
   line", which reads as a fallback in every missing case; the hard stop for an expired,
   revoked or untrusted identity (scripts/sign-local.sh:60-63) appears only at
   site/src/content/docs/install.md:62-63. A release engineer following the runbook can be
   surprised by a failure the runbook does not name.
4. Notarization failure is reported as a rejection. The submit line swallows a non-zero exit
   (scripts/sign-local.sh:87), prints whatever JSON was written (scripts/sign-local.sh:88)
   and exits with "notarization not Accepted" (scripts/sign-local.sh:89). If notarytool never
   reached Apple, the file can be empty and the reader is told the submission was not
   accepted, when nothing was submitted. This matches CI (release.yml:72-76), so it is a
   pre-existing pattern rather than a new defect, but the local path is where a developer
   will hit a flaky network first.
5. Ad-hoc is the default for anyone without the LLC certificate, including forks and CI
   machines. The default identity string names the LLC team (scripts/sign-local.sh:22), so a
   fork with its own Developer ID and no `CHEAPSHOT_SIGN_IDENTITY` gets an ad-hoc build and a
   message saying "no Developer ID identity in a keychain", which is untrue for that fork. install.md:67-68 explains the override,
   so this is documented, but the message itself (scripts/sign-local.sh:75) does not mention
   the variable.
6. Checked and not a risk: the `NOTARY_PROFILE` quoting is sound. Makefile:48 is
   `$(subst ','\'',$(NOTARY_PROFILE))`, which turns each `'` into `'\''` (close, escaped quote,
   reopen) inside the single-quoted assignment, the standard shell idiom. A copy of the two
   recipe lines run with `NOTARY_PROFILE="o'brien"` passed `--notarize` and `o'brien` as two
   words, and a profile with a space stayed one word.
7. `make sign` always rebuilds. Because `sign` depends on the phony `build`
   (Makefile:47), every invocation pays a full universal release build, and with
   `NOTARY_PROFILE` set it also pays a notarization round trip, which Apple rate-limits. That
   is the intended freshness guarantee, not a bug, but a loop of re-signing one binary is
   slow.

## Test coverage

There is no automated coverage of the new code. None of the repository's test suites (the Swift
suites under `Tests/`, the plugin shell tests under `plugin/tests/`, the MCP tests under
`mcp/test/`) touches it, and
`scripts/sign-local.sh` is referenced nowhere outside the Makefile, the changelog and the two
docs (only Makefile:49 invokes it). CI does not run it either: the macOS build job runs
`make build check` (ci.yml:70) and the other macOS job runs `make build` (ci.yml:156), while
the list of scripts ci.yml must run (scripts/check-workflows.sh:37-39) does not include
`sign-local.sh`. So a later edit to the identity lookup, the option parsing or the notary
status check would be caught by review only.

What the commit does add in place of tests is a smoke check inside the target: the recipe runs
`./cheapshot --version` after signing and fails if the signed binary does not run
(Makefile:50), which catches a signature that breaks execution but not a wrong certificate, a
missed notarization or a misparsed identity list. The script is POSIX sh and passes `sh -n`
(checked here), and the notarization status decision is the same expression CI uses
(release.yml:76, scripts/sign-local.sh:89), so the one branch that can be compared against
CI matches.

The manual path is the only end-to-end proof: docs/release.md:119-121 walks a Mac with the
LLC identity and a stored notary profile through import, `make sign` and the notarized
variant, and site/src/content/docs/install.md:59-68 covers the ad-hoc case for a reader
without the certificate.

## Follow-ups

1. Give the script a test. Either add `scripts/test-sign-local.sh` that puts fake `security`,
   `codesign` and `xcrun` shims first on PATH and asserts the ad-hoc message
   (scripts/sign-local.sh:75), the invalid-identity exit (scripts/sign-local.sh:60-63), the
   missing-override exit (scripts/sign-local.sh:68-70) and the usage exits
   (scripts/sign-local.sh:29, :40), or add a macOS CI job that runs `make sign` and accepts
   the ad-hoc branch, which GitHub's runners hit because they hold no Developer ID. Only with
   such a job does it make sense to add `sign-local.sh` to the list at
   scripts/check-workflows.sh:37-39, which requires ci.yml to run each named script.
2. Say in docs/release.md:117 and site/src/content/docs/install.md:59-68 that the Developer
   ID path needs network access for the secure timestamp, and consider a
   `--timestamp=none` escape for offline work (scripts/sign-local.sh:65).
3. Make `make install` install the existing signed `./cheapshot` without rebuilding it (a
   `sign` dependency would rebuild and re-sign under `sudo`, without the login keychain), so the natural
   `make sign && sudo make install` order cannot silently lose the signature
   (Makefile:55-57).
4. Add the invalid-identity stop to docs/release.md:117, matching
   site/src/content/docs/install.md:62-63.
5. Report a notarytool transport failure separately from a rejected submission, for example
   by testing the JSON file for non-empty content before the status grep
   (scripts/sign-local.sh:86-89).
6. Name `make sign` in README.md:37-38, where only `make` and `sudo make install` appear
   today, so the source-build path does not read as ad-hoc only.
