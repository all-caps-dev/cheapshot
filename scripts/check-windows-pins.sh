#!/bin/sh
# CHE-46: every action in windows-weekly.yml's windows-core job (in ci.yml until 2026-12-12) is pinned to a full 40-character commit SHA
# with its release tag in a trailing comment (`uses: owner/repo@<sha> # vX.Y.Z`), so a moved tag
# cannot change what the Windows job runs.
# Usage: sh scripts/check-windows-pins.sh [workflow file]   (default: .github/workflows/windows-weekly.yml)
set -e
cd "$(dirname "$0")/.."
f="${1:-.github/workflows/windows-weekly.yml}"
# Ruby: the step list comes from the parsed YAML, so step layout (extra spaces, flow maps, quoted
# keys) cannot hide a step. YAML drops comments, so the `# vX.Y.Z` tag is then checked against the
# raw text: some line must carry that exact `uses:` value followed by the comment.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  job = ((y || {})["jobs"] || {})["windows-core"] or abort("#{ARGV[0]}: windows-core: job missing")
  uses = (job["steps"] || []).map { |s| s.is_a?(Hash) ? s["uses"] : nil }.compact
  uses << job["uses"] if job["uses"]
  abort("#{ARGV[0]}: windows-core: no uses: steps found") if uses.empty?
  raw = File.readlines(ARGV[0]).map(&:rstrip)
  bad = uses.reject do |u|
    u.is_a?(String) && u =~ /\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.\/-]+@[0-9a-f]{40}\z/ &&
      raw.any? { |l| l =~ /uses"?\s*:\s*"?#{Regexp.escape(u)}"?\s+# v[0-9]+\.[0-9]+\.[0-9]+\s*\z/ }
  end
  abort("#{ARGV[0]}: windows-core: pin each action to a 40-character SHA with a # vX.Y.Z comment: " + bad.map(&:to_s).join("; ")) unless bad.empty?
' "$f"
