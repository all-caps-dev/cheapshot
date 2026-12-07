# Docs check: Homebrew packaging README against the formula (CHE-575)

Read-only check of `packaging/homebrew/README.md` against `packaging/homebrew/cheapshot.rb`, `scripts/check-formula.sh`, `scripts/render-formula.sh` and `.github/workflows/release.yml`. No packaging file was changed. Scope: the DeepSeek build, rechecked in the Claude review against the current tree origin/main e5a2ec19; every file:line below is against that tree.

## Summary

The README describes the render pipeline accurately in its main shape: the formula is the source of truth, `scripts/render-formula.sh` swaps only `url` and `sha256`, `scripts/check-formula.sh` checks both the source and the rendered copy, and the tap job commits the rendered file to `all-caps-dev/homebrew-tap`. One statement is contradicted by the files it cites (item 2), and one is loose wording (item 1):

1. README:3 says "The `url` and `sha256` in this file are placeholders." Both values are replaced on every render (`scripts/render-formula.sh:21`), so in that sense the claim holds. But the `url` at cheapshot.rb:4 is not free text: it is a real `v0.6.6` release URL, and `scripts/check-formula.sh:8` requires a `releases/download/vX.Y.Z/cheapshot-vX.Y.Z-macos.zip` URL while `scripts/render-formula.sh:19` requires exactly one `url` line, so an arbitrary placeholder URL would fail CI. Only the `sha256` at cheapshot.rb:5 is an obvious placeholder (64 zeros).
2. README:3 says "On every `v*` tag, `release.yml`'s tap job runs ...". `release.yml:121` skips prerelease tags (any tag containing `-`), and `release.yml:7` and `release.yml:28` only run the tap job when `COMMITTER_TOKEN` is set.

The history claim (README:5) and the version claim (README:5) match the formula and the release workflow comments: the formula URL is `v0.6.6` (cheapshot.rb:4), and `release.yml:115-116` records that `mislav/bump-homebrew-formula-action` was used up to `v0.6.5` and changed only `url` and `sha256`.

## Claims checked

| # | Claim (README line) | Proof or contradiction (file:line) | Verdict |
|---|---|---|---|
| 1 | `cheapshot.rb` is the source of truth for the tap's `Formula/cheapshot.rb` (README:3) | `scripts/render-formula.sh:3,16,21` renders from this file; `release.yml:142,166` writes the rendered output over the tap formula | Holds |
| 2 | On every `v*` tag, `release.yml`'s tap job runs `scripts/render-formula.sh` (README:3) | `release.yml:121` gates on `!contains(github.ref_name, '-')` and on `needs.secrets.outputs.tap == 'true'`; `release.yml:142` runs the render script | Contradicted in part (see Mismatches) |
| 3 | The render prints this file with only `url` and `sha256` swapped (README:3) | `scripts/render-formula.sh:21` replaces only the two lines; `scripts/check-formula.sh:18` asserts the diff is exactly 4 lines (2 removed, 2 added) | Holds |
| 4 | The rendered result is committed to `all-caps-dev/homebrew-tap` (README:3) | `release.yml:143` clones the tap, `release.yml:166` copies the rendered file, `release.yml:172` commits | Holds |
| 5 | A change here (a new `depends_on`, a new test) reaches brew users with the next release (README:3) | `cheapshot.rb:8` carries `depends_on "jq"`; `scripts/check-formula.sh:17` proves the rendered copy keeps it; `cheapshot.rb:15-17` is the test block; `scripts/check-formula.sh:11` requires `--version` in the source and `scripts/check-formula.sh:18` (a 4-line diff) proves the rendered copy keeps everything but `url` and `sha256` | Holds |
| 6 | The `url` and `sha256` in this file are placeholders (README:3) | `cheapshot.rb:4` is a concrete `.../download/v0.6.6/cheapshot-v0.6.6-macos.zip` URL; `cheapshot.rb:5` is 64 zeros; `scripts/check-formula.sh:8` requires the URL to match the `vX.Y.Z` release shape | Loose wording for `url`: replaced on render, but must stay a well-formed release URL (M1) |
| 7 | `scripts/check-formula.sh` (CI) checks the file and the rendered copy (README:3) | `scripts/check-formula.sh:4-11` checks the source file; `scripts/check-formula.sh:13-20` renders `v9.8.7` and checks the result, including rejecting bad tags and bad sha256 | Holds |
| 8 | The `brew style` step needs write access to Homebrew's vendor folder (README:3) | `scripts/check-formula.sh:21-22` states why; `scripts/check-formula.sh:27-35` computes `$(brew --repository)/Library/Homebrew/vendor`, then runs `brew style` on a temp copy of the rendered formula | Holds |
| 9 | Only the self-hosted CI runner may skip `brew style`, with a warning (README:3) | `scripts/check-formula.sh:29-31` skips only when `CHEAPSHOT_BREW_STYLE_OPTIONAL=true` and the vendor folder is not writable, prints a note, and adds a `::warning` annotation under GitHub Actions; `.github/workflows/ci.yml:74` sets the flag only when `runner.environment == 'self-hosted'` | Holds |
| 10 | Everywhere else `brew style` runs and must pass (README:3) | `scripts/check-formula.sh:32-36` runs `brew style` and exits 1 on failure, but only inside `if command -v brew` (`scripts/check-formula.sh:27`): on a machine without `brew` the step is skipped with no note and the script still prints `ok: formula` (`scripts/check-formula.sh:38`). CI runs the script on a macOS runner (`.github/workflows/ci.yml:48,75`), where `brew` is present | Holds where `brew` is installed (see M4) |
| 11 | After a formula change, run `scripts/check-formula.sh` on a Mac that can write to Homebrew (README:3) | `scripts/check-formula.sh:27-36` only skips `brew style` under the opt-in flag; the install step (`cheapshot.rb:12`) is exercised by `brew install`, not by the script | Holds (the install step itself is not checked by the script) |
| 12 | Up to `v0.6.5` the tap was bumped by `mislav/bump-homebrew-formula-action` (README:5) | Not provable from `cheapshot.rb` alone; `release.yml:115-116` states the same history | Consistent, external to the formula |
| 13 | That action changed only `url` and `sha256`, so the tap never got `depends_on "jq"` (README:5) | `release.yml:115-116` says it changed only `url` and `sha256` and that is how the tap lost `jq`; `cheapshot.rb:8` now carries `jq` | Consistent |
| 14 | `v0.6.6` is the first release written by the render step (README:5) | `cheapshot.rb:4` points at `v0.6.6`; `release.yml:115-116` places the action only up to `v0.6.5` | Consistent |
| 15 | Install steps: the formula installs the `cheapshot` binary (implied by README:3 "reaches brew users") | `cheapshot.rb:11-13` (`bin.install "cheapshot"`); `cheapshot.rb:8-9` add `depends_on "jq"` and `depends_on macos: :ventura` | Holds |
| 16 | Test block: the formula's `test` runs `cheapshot --version` (implied by README:3 "a new test") | `cheapshot.rb:15-17`; `scripts/check-formula.sh:11` requires `--version` in the source and `scripts/check-formula.sh:18` (the 4-line diff) keeps the block in the rendered copy | Holds |

## Mismatches

| # | README claim | Contradicting evidence | Fix |
|---|---|---|---|
| M1 (wording, low) | "The `url` and `sha256` in this file are placeholders" (README:3) | Both are replaced on render (`scripts/render-formula.sh:21`), but `cheapshot.rb:4` is a real `v0.6.6` release URL and must stay one: `scripts/check-formula.sh:8` rejects a URL that is not `.../download/vX.Y.Z/cheapshot-vX.Y.Z-macos.zip`, and `scripts/render-formula.sh:19` requires exactly one `url` line | Optionally reword to "the `sha256` is a placeholder; the `url` must stay a well-formed `vX.Y.Z` release URL" |
| M2 | "On every `v*` tag, `release.yml`'s tap job runs ..." (README:3) | `release.yml:121` skips prerelease tags (any tag with `-`); `release.yml:7,28` run the tap job only when `COMMITTER_TOKEN` is set | Reword to "on every stable `v*` tag with `COMMITTER_TOKEN` set" |
| M3 | "Up to `v0.6.5` ... which changed only `url` and `sha256`" (README:5) reads as a claim about the tap formula history | The formula file itself cannot show this; only `release.yml:115-116` carries the history | No change needed; the README cites the same history as the workflow comment (not a mismatch, listed for completeness) |
| M4 (low) | "everywhere else it runs and must pass" (README:3) | `scripts/check-formula.sh:27` wraps the whole `brew style` step in `if command -v brew`; without `brew` it is skipped silently and the script ends `ok: formula` (`scripts/check-formula.sh:38`) | Say the step needs `brew` on PATH, or have the script print a note when it skips for that reason |

No mismatch was found in the install steps (`cheapshot.rb:11-13`), the `depends_on` lines (`cheapshot.rb:8-9`), the test block (`cheapshot.rb:15-17`), or the other CI checks in `scripts/check-formula.sh` (lines 4-20). The same "on every v* tag" wording as M2 also appears in the comment at `scripts/render-formula.sh:4`.

## Follow-ups

1. Optionally reword README:3 so the placeholder sentence says the `url` must stay a well-formed release URL (M1). Wording only.
2. Reword README:3 so the tap job description says "every stable `v*` tag with `COMMITTER_TOKEN` set" (M2). Prerelease tags never reach the tap (`release.yml:118,121`).
3. Optionally add a check to `scripts/check-formula.sh` that the two version numbers in the source `url` are the same (the regex at `scripts/check-formula.sh:8` checks only the shape, so `.../download/v1.2.3/cheapshot-v4.5.6-macos.zip` would pass). Advisory only; the render step overwrites the URL, so a stale version here does not reach users.
4. The README does not say that `brew install` is what exercises `cheapshot.rb:11-13`; consider one sentence saying the install step is only proven by a real `brew install`, not by `scripts/check-formula.sh`.
5. Make the no-`brew` case visible in `scripts/check-formula.sh:27` (a note like the self-hosted skip at line 30), or say in README:3 that `brew style` runs only where `brew` is on PATH (M4).
