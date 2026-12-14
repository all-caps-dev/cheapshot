#!/bin/sh
# A change to plugin/.mcp.json must come with a plugin version bump (CHE-736). Usage:
#   scripts/check-plugin-pin-bump.sh [base-ref]      (default origin/main)
#
# Claude Code caches a plugin by its version, so a PR that moves the cheapshot-mcp pin (or changes
# plugin/.mcp.json any other way) while plugin.json keeps its version never reaches an install
# that cached that version: those users keep the old pin. This compares HEAD with its merge base
# on base-ref and, when plugin/.mcp.json changed there, requires the plugin version in
# plugin/.claude-plugin/plugin.json and .claude-plugin/marketplace.json to be higher than at the
# merge base and also higher than at the tip of base-ref: main may have bumped the plugin since
# the branch left it (to the same version this branch bumped to, say), and a version main already
# has would not reach installs that cached it either. scripts/check-plugin.sh already requires the
# two files to be equal.
# It reads git only, so it needs the base in history: in CI, after the fetch the golden check
# makes; locally, `git fetch origin main` first. From main itself there is nothing to compare.
# GitHub does not rerun a PR's CI when main moves, so a PR that was green before another PR bumped
# the plugin can pass with a version main already has. Before merging a PR that changes
# plugin/.mcp.json, rerun it on the PR head after a fresh fetch, which compares against the new tip:
#   git fetch origin main && scripts/check-plugin-pin-bump.sh
# Exit 0: the pin did not change, or the plugin version went up. Exit 1: the pin changed and the
# version did not go up (bump both files). Exit 2: usage.
# scripts/test-check-plugin-pin-bump.sh tests it.
set -e
cd "$(dirname "$0")/.."
command -v jq >/dev/null || { echo "jq is required (brew install jq)" >&2; exit 2; }

base="${1:-origin/main}"
if ! git rev-parse -q --verify "$base^{commit}" >/dev/null; then
  echo "check-plugin-pin-bump: base ref '$base' not found (fetch it first: git fetch origin main)" >&2
  exit 2
fi
mb=$(git merge-base "$base" HEAD) || { echo "check-plugin-pin-bump: no merge base with '$base' (shallow clone? fetch more history)" >&2; exit 2; }

pin=plugin/.mcp.json
plugin=plugin/.claude-plugin/plugin.json
market=.claude-plugin/marketplace.json

if git diff --quiet "$mb" HEAD -- "$pin"; then
  echo "ok: $pin unchanged since $(git rev-parse --short "$mb")"
  exit 0
fi

# The version a file held at a commit, or empty when the file or field is missing there.
version_at() {  # commit, file, jq filter
  git show "$1:$2" 2>/dev/null | jq -r "$3 // empty" 2>/dev/null || true
}

# 0 when $1 is a higher X.Y.Z than $2. Both must be X.Y.Z; anything else is not higher.
is_semver() { printf '%s' "$1" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+'; }
higher() {
  is_semver "$1" && is_semver "$2" || return 1
  old_ifs=$IFS; IFS=.
  # shellcheck disable=SC2086
  set -- $1 $2
  IFS=$old_ifs
  [ "$1" -gt "$4" ] && return 0; [ "$1" -lt "$4" ] && return 1
  [ "$2" -gt "$5" ] && return 0; [ "$2" -lt "$5" ] && return 1
  [ "$3" -gt "$6" ]
}

tip=$(git rev-parse "$base^{commit}")
fail=0
for spec in "$plugin|.version" "$market|.plugins[0].version"; do
  file=${spec%%|*}; filter=${spec#*|}
  was=$(version_at "$mb" "$file" "$filter")
  now=$(version_at HEAD "$file" "$filter")
  if [ -z "$was" ]; then
    echo "check-plugin-pin-bump: $file has no version at the merge base; nothing to compare" >&2
  elif ! higher "$now" "$was"; then
    echo "check-plugin-pin-bump: $pin changed but $file version is ${now:-missing} (was $was): bump it, since Claude Code caches plugins by version and installs that cached $was would keep the old pin" >&2
    fail=1
    continue
  fi
  # The base moved on since the merge base: the version must beat its tip too.
  [ "$tip" = "$mb" ] && continue
  on_tip=$(version_at "$tip" "$file" "$filter")
  if [ -z "$on_tip" ]; then
    echo "check-plugin-pin-bump: $file has no version at $base; nothing to compare there" >&2
  elif ! higher "$now" "$on_tip"; then
    echo "check-plugin-pin-bump: $pin changed but $file version is ${now:-missing} and $base already has $on_tip: bump it above $on_tip, since installs that cached $on_tip would keep the old pin" >&2
    fail=1
  fi
done
[ "$fail" = 0 ] || exit 1
echo "ok: $pin changed and the plugin version went up to $(version_at HEAD "$plugin" .version)"
