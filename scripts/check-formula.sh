#!/bin/sh
set -e
f=packaging/homebrew/cheapshot.rb
test -f "$f" || { echo "formula missing"; exit 1; }
ruby -c "$f" >/dev/null || { echo "formula does not parse"; exit 1; }
grep -q 'license "MIT"' "$f" || { echo "formula license is not MIT"; exit 1; }
grep -q 'depends_on macos: :ventura' "$f" || { echo "formula must use depends_on macos: :ventura"; exit 1; }
grep -Eq 'releases/download/v[0-9]+\.[0-9]+\.[0-9]+/cheapshot-v[0-9]+\.[0-9]+\.[0-9]+-macos\.zip' "$f" || { echo "formula url is wrong"; exit 1; }
# The plugin's Read hook needs jq; the tap formula is rendered from this file (scripts/render-formula.sh).
grep -q 'depends_on "jq"' "$f" || { echo "formula must depend on jq"; exit 1; }
grep -q -- '--version' "$f" || { echo "formula test block must run --version"; exit 1; }
# The rendered tap formula: only url and sha256 change, jq survives, and bad input is refused.
sha=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
r="$(scripts/render-formula.sh v9.8.7 "$sha")"
printf '%s\n' "$r" | grep -qF 'url "https://github.com/all-caps-dev/cheapshot/releases/download/v9.8.7/cheapshot-v9.8.7-macos.zip"' || { echo "rendered url is wrong"; exit 1; }
printf '%s\n' "$r" | grep -qF "sha256 \"$sha\"" || { echo "rendered sha256 is wrong"; exit 1; }
printf '%s\n' "$r" | grep -q 'depends_on "jq"' || { echo "rendered formula lost jq"; exit 1; }
test "$(printf '%s\n' "$r" | diff "$f" - | grep -c '^[<>]')" = 4 || { echo "render changed more than url and sha256"; exit 1; }
if scripts/render-formula.sh 'v1.0.0|x' "$sha" >/dev/null 2>&1; then echo "render accepted a bad tag"; exit 1; fi
if scripts/render-formula.sh v1.0.0 abc >/dev/null 2>&1; then echo "render accepted a bad sha256"; exit 1; fi
# brew style installs or cleans its rubocop gems in Homebrew's own vendor folder first, so it
# fails for a user who cannot write there, such as the self-hosted CI runners' user. Only a runner
# that opts in (ci.yml sets CHEAPSHOT_BREW_STYLE_OPTIONAL=true on self-hosted runners) may skip
# it, and only when that folder is not writable; the skip prints a note and, in GitHub Actions, a
# warning annotation. Everywhere else brew style always runs and its failure fails this script.
# The vendor folder is under the Homebrew repository, which differs from the prefix on Intel Macs.
if command -v brew >/dev/null; then
  v="$(brew --repository)/Library/Homebrew/vendor"
  if [ "${CHEAPSHOT_BREW_STYLE_OPTIONAL:-}" = true ] && [ ! -w "$v" ]; then
    echo "note: skipped brew style: this self-hosted runner cannot write to Homebrew's vendor folder"
    [ -z "${GITHUB_ACTIONS:-}" ] || echo "::warning file=packaging/homebrew/cheapshot.rb::brew style skipped on this self-hosted runner; run scripts/check-formula.sh locally after a formula change"
  else
    t="$(mktemp -d)"; trap 'rm -rf "${t:?}"' EXIT
    d="$t/homebrew-tap/Formula"; mkdir -p "$d"; printf '%s\n' "$r" > "$d/cheapshot.rb"
    brew style "$d/cheapshot.rb" || { echo "brew style failed"; exit 1; }
  fi
fi
echo "ok: formula"
