#!/bin/sh
# Mac Catalyst has AppKit importable but not usable, so platform code is guarded with
# os(macOS), never canImport(AppKit) (CS-12, PR #51). CI builds no Catalyst target, so this grep
# is what keeps a canImport(AppKit) from coming back unnoticed. It needs no Xcode, so it runs on
# every pull request in ci.yml's ubuntu `checks` job, and again inside scripts/check-ios-core.sh.
# Fails closed: only grep's "no match" (1) passes; a match (0), an error (2) or a missing grep
# (127) stops the run. scripts/test-check-ios-core.sh covers it through check-ios-core.sh.
set -e
cd "$(dirname "$0")/.."
rc=0
grep -rn --include='*.swift' 'canImport(AppKit)' Sources Tests Package.swift >&2 || rc=$?
case "$rc" in
  1) ;;
  0) echo "check-no-canimport-appkit: use #if os(macOS), not canImport(AppKit) (Mac Catalyst)" >&2; exit 1 ;;
  *) echo "check-no-canimport-appkit: the canImport(AppKit) guard could not run (grep exit $rc)" >&2; exit 1 ;;
esac
