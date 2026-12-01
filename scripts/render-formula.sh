#!/bin/sh
# POSIX sh. Prints the tap's Formula/cheapshot.rb for one release: packaging/homebrew/cheapshot.rb
# (the source of truth) with only its url and sha256 lines replaced. release.yml's tap job writes
# this output to the tap on every v* tag, so a formula change made here (such as depends_on "jq")
# reaches brew users with the next release instead of staying behind in this repository.
# Usage: scripts/render-formula.sh vX.Y.Z <64-hex sha256>
set -eu
cd "$(dirname "$0")/.."
tag="${1:?usage: render-formula.sh vX.Y.Z sha256}"
sha="${2:?usage: render-formula.sh vX.Y.Z sha256}"
# The tag goes into a URL and a sed replacement, so allow only the shapes release.yml tags carry.
printf '%s\n' "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$' \
  || { echo "render-formula: bad tag: $tag" >&2; exit 2; }
printf '%s\n' "$sha" | grep -Eq '^[0-9a-f]{64}$' \
  || { echo "render-formula: bad sha256: $sha" >&2; exit 2; }
f=packaging/homebrew/cheapshot.rb
url="https://github.com/all-caps-dev/cheapshot/releases/download/$tag/cheapshot-$tag-macos.zip"
# Exactly one url line and one sha256 line, or the source has drifted from what this expects.
test "$(grep -Ec '^  url "' "$f")" = 1 || { echo "render-formula: $f needs exactly one url line" >&2; exit 1; }
test "$(grep -Ec '^  sha256 "' "$f")" = 1 || { echo "render-formula: $f needs exactly one sha256 line" >&2; exit 1; }
sed -e "s|^  url \".*\"\$|  url \"$url\"|" -e "s|^  sha256 \".*\"\$|  sha256 \"$sha\"|" "$f"
