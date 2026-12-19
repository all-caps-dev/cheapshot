#!/bin/sh
# Decides whether a pull request needs the macOS test jobs (CHE-182; test-core, test-portable and test-slow-*, CHE-226).
# Reads changed paths, one per line, on stdin and prints one line for $GITHUB_OUTPUT:
#   code=false  every path is documentation, so the macOS test jobs can be skipped
#   code=true   anything else, including no paths at all (fail open: when unsure, run the tests)
#
# Documentation means docs/**, site/** and any other *.md, with these exceptions, which always
# count as code:
#   - anything under Sources/, Tests/, plugin/, scripts/, .github/, and any Package.* file
#   - README.md, CHANGELOG.md and site/src/content/docs/*.md, because `swift test` reads them
#     (testRepoTextSweep in Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift)
# scripts/test-ci-changes.sh tests this script.
set -e

code=false
seen=0
while IFS= read -r p || [ -n "$p" ]; do
  [ -n "$p" ] || continue
  seen=1
  # POSIX sh: in a case pattern, * also matches /, so docs/* covers every depth.
  case "$p" in
    Sources/* | Tests/* | plugin/* | scripts/* | .github/* | Package.* | */Package.*) code=true ;;
    README.md | CHANGELOG.md | site/src/content/docs/*.md) code=true ;;
    docs/* | site/* | *.md) ;;
    *) code=true ;;
  esac
done

[ "$seen" = 1 ] || code=true
echo "code=$code"
