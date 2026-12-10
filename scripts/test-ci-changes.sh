#!/bin/sh
# Tests for scripts/ci-changes.sh: which pull requests skip the macOS test jobs (CHE-182).
set -e
cd "$(dirname "$0")/.."

fail=0
# expect <want> <paths, one per line>
expect() {
  want="$1"
  got="$(printf '%s' "$2" | sh scripts/ci-changes.sh)"
  if [ "$got" != "code=$want" ]; then
    echo "FAIL: want code=$want, got $got for:"
    printf '%s\n' "$2" | sed 's/^/  /'
    fail=1
  fi
}

# Documentation only: skip.
expect false 'docs/analysis/review-PR-60.md'
expect false 'docs/analysis/CHE-143-pixelsize-pins.md
docs/measurements/mask-fence-cost-2026-11.md'
expect false 'docs/site-colors.txt'
expect false 'site/astro.config.mjs
site/src/components/Hero.astro'
expect false 'mcp/README.md'
expect false 'site/src/content/docs/guides/deep.mdx'
# No trailing newline on the last path still counts.
expect false "$(printf 'docs/a.md\ndocs/b.md')"

# Code, or a doc that `swift test` reads: run.
expect true 'Sources/CheapshotCore/Mask/Masker.swift'
expect true 'Tests/CheapshotPortableTests/Golden/README.md'
expect true 'plugin/skills/cheapshot/SKILL.md'
expect true 'scripts/check-workflows.sh'
expect true '.github/workflows/ci.yml'
expect true 'Package.swift'
expect true 'Package.resolved'
expect true 'Makefile'
expect true 'mcp/package.json'
expect true 'README.md'
expect true 'CHANGELOG.md'
expect true 'site/src/content/docs/ledger.md'
# The Codex plugin needs no routing of its own: its checks run in the plugin-and-mcp job, which
# runs on every pull request. Its scripts and manifests count as code; its skill is a doc.
expect true 'codex-plugin/hooks/cheapshot-view-image.sh'
expect true '.agents/plugins/marketplace.json'
expect false 'codex-plugin/skills/cheapshot/SKILL.md'
# One code path among docs is enough.
expect true 'docs/analysis/x.md
Sources/CheapshotCLI/Runner.swift'
# Nothing to go on: fail open.
expect true ''

[ "$fail" = 0 ] || exit 1
echo "ok: ci-changes classifies docs-only and code changes"
