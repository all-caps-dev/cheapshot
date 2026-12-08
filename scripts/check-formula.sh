#!/bin/sh
set -e
f=packaging/homebrew/cheapshot.rb
test -f "$f" || { echo "formula missing"; exit 1; }
ruby -c "$f" >/dev/null || { echo "formula does not parse"; exit 1; }
grep -q 'license "MIT"' "$f" || { echo "formula license is not MIT"; exit 1; }
grep -q 'depends_on macos: :ventura' "$f" || { echo "formula must use depends_on macos: :ventura"; exit 1; }
grep -Eq 'releases/download/v[0-9]+\.[0-9]+\.[0-9]+/cheapshot-v[0-9]+\.[0-9]+\.[0-9]+-macos\.zip' "$f" || { echo "formula url is wrong"; exit 1; }
# CHE-718: the two version numbers in the url must match (.../download/vA/cheapshot-vB-macos.zip
# with A = B). The shape check above passes a hand-edited url whose two versions differ.
# url_versions prints "A B" for a url of that shape and nothing for any other url.
# It takes the first double-quoted string on the line and anchors on both ends, so a trailing
# comment or a suffix such as .zip.bak cannot satisfy it.
url_versions() {
  printf '%s\n' "$1" | sed -n 's#^[^"]*"https://github\.com/all-caps-dev/cheapshot/releases/download/v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)/cheapshot-v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)-macos\.zip".*#\1 \2#p'
}
url_versions_match() {
  v="$(url_versions "$1")"
  [ -n "$v" ] || return 1
  a="${v%% *}"
  b="${v##* }"
  [ "$a" = "$b" ]
}
# Self-test: a url whose two versions differ must be rejected. Without this, a broken comparison
# could pass every run that sees only the matching formula in the tree.
if url_versions_match '  url "https://github.com/all-caps-dev/cheapshot/releases/download/v1.2.3/cheapshot-v4.5.6-macos.zip"'; then
  echo "formula url version check accepted v1.2.3 and v4.5.6 as matching"; exit 1
fi
if url_versions_match '  url "https://github.com/all-caps-dev/cheapshot/releases/download/v1.2.3/cheapshot-v4.5.6-macos.zip" # /download/v1.2.3/cheapshot-v1.2.3-macos.zip"'; then
  echo "formula url version check read a trailing comment"; exit 1
fi
if url_versions_match '  url "https://github.com/all-caps-dev/cheapshot/releases/download/v1.2.3/cheapshot-v1.2.3-macos.zip.bak"'; then
  echo "formula url version check accepted a suffix after .zip"; exit 1
fi
url_versions_match '  url "https://github.com/all-caps-dev/cheapshot/releases/download/v1.2.3/cheapshot-v1.2.3-macos.zip"' || { echo "formula url version check rejected a good url"; exit 1; }
test "$(grep -cE '^[[:space:]]*url "' "$f")" = 1 || { echo "formula must have exactly one url line"; exit 1; }
url="$(grep -E '^[[:space:]]*url "' "$f")"
if ! url_versions_match "$url"; then
  echo "formula url is malformed or its two versions differ"; exit 1
fi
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
else
  # CHE-718: make the no-brew skip visible, the way the self-hosted skip above is.
  echo "note: brew style skipped, brew not found"
fi
echo "ok: formula"
