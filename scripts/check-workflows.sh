#!/bin/sh
# Parses every workflow and asserts the lines the plan depends on.
set -e
cd "$(dirname "$0")/.."
for f in .github/workflows/*.yml .github/workflows/*.yaml; do
  test -e "$f" || continue
  # aliases: true so anchors parse under Psych 4 (Ruby 3); older Psych has no such keyword and allows them anyway
  ruby -ryaml -e "begin; YAML.load_file('$f', aliases: true); rescue ArgumentError; YAML.load_file('$f'); end" || { echo "$f does not parse"; exit 1; }
done
grep -q 'swift test' .github/workflows/ci.yml || { echo "ci.yml lacks swift test"; exit 1; }
grep -q 'make build check' .github/workflows/ci.yml || { echo "ci.yml lacks make build check"; exit 1; }
r=.github/workflows/release.yml
grep -q "tags: \['v\*'\]" $r || { echo "release.yml does not trigger on v* tags"; exit 1; }
grep -q 'make build check' $r || { echo "release.yml must build with make, not swiftc"; exit 1; }
grep -q 'mislav/bump-homebrew-formula-action@v4' $r || { echo "bump action not pinned to v4"; exit 1; }
grep -q 'create-pullrequest: false' $r || { echo "bump action must commit directly"; exit 1; }
grep -q 'xcrun notarytool submit' $r || { echo "release.yml does not notarize"; exit 1; }
grep -q 'softprops/action-gh-release@v2' $r || { echo "release action not pinned to v2"; exit 1; }
grep -q 'homebrew-tap: all-caps-dev/homebrew-tap' $r || { echo "wrong tap"; exit 1; }
grep -q 'ditto -c -k --norsrc' $r || { echo "zip must place the binary at the archive root"; exit 1; }
grep -q 'cheapshot-.*-macos\.zip' $r || { echo "release asset name changed"; exit 1; }
grep -q 'notarization not Accepted' $r || { echo "release.yml must assert the notarization status"; exit 1; }
grep -qF '[[:space:]]*:[[:space:]]*"Accepted"' $r || { echo "notarization guard must tolerate notarytool's pretty-printed JSON spacing"; exit 1; }
p=.github/workflows/pages.yml
test -f $p || { echo "$p missing"; exit 1; }
grep -q 'withastro/action@v6' $p || { echo "pages.yml must use withastro/action@v6"; exit 1; }
grep -q 'actions/deploy-pages@v5' $p || { echo "pages.yml must use deploy-pages@v5"; exit 1; }
grep -q "path: ./site" $p || { echo "pages.yml must point withastro/action at ./site"; exit 1; }
grep -q "'site/\*\*'" $p || { echo "pages.yml must include site/** in its paths"; exit 1; }
grep -q 'check-site.sh' $p || { echo "pages.yml must gate the deploy on scripts/check-site.sh"; exit 1; }
grep -q 'scripts/check-formula.sh' .github/workflows/ci.yml || { echo "ci.yml lacks scripts/check-formula.sh"; exit 1; }
for s in check-license check-workflows check-readme check-plugin check-mcp; do
  grep -q "scripts/$s.sh" .github/workflows/ci.yml || { echo "ci.yml lacks scripts/$s.sh"; exit 1; }
done
grep -q "^  plugin-and-mcp:" .github/workflows/ci.yml || { echo "ci.yml lacks the plugin-and-mcp job"; exit 1; }
grep -q "cache-dependency-path: mcp/package-lock.json" .github/workflows/ci.yml || { echo "plugin-and-mcp job must cache npm against mcp/package-lock.json"; exit 1; }
n=.github/workflows/npm-publish.yml
test -f $n || { echo "$n missing"; exit 1; }
grep -q "tags: \['mcp-v\*'\]" $n || { echo "npm-publish.yml must trigger on mcp-v* tags only"; exit 1; }
grep -q 'id-token: write' $n || { echo "npm-publish.yml needs id-token: write for trusted publishing"; exit 1; }
grep -q 'npm publish --provenance' $n || { echo "npm-publish.yml must publish with --provenance"; exit 1; }
grep -q 'runs-on: ubuntu-latest' $n || { echo "npm-publish.yml must run on a GitHub-hosted runner"; exit 1; }
if grep -q 'NODE_AUTH_TOKEN\|NPM_TOKEN' $n; then echo "npm-publish.yml must not use a stored npm token"; exit 1; fi
# CHE-136: the redact engine's per-suite floors run in the macOS test job (gating) and in the
# windows-core job (gating once `windows-core` joins the `gating` list below). A step with
# continue-on-error, an if: (on the step or the job) or extra shell around the script does not gate. CHE-135: the test job has a time limit, so a hung
# test cannot hold the runner for the 6-hour default.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  script = "scripts/check-redact-portable-tests.sh"
  gating = %w[test]
  bad = []
  { "test" => nil, "windows-core" => "bash" }.each do |job, shell|
    j = y.dig("jobs", job)
    if j.nil? then bad << "#{job}: job missing"; next; end
    must_gate = gating.include?(job)
    bad << "#{job}: job-level continue-on-error" if must_gate && j.key?("continue-on-error") && j["continue-on-error"] != false
    bad << "#{job}: job-level if: (the job could be skipped)" if must_gate && j.key?("if")
    steps = (j["steps"] || []).select { |s| s["run"].to_s.include?(script) }
    bad << "#{job}: no step runs #{script}" if steps.empty?
    steps.each do |s|
      # Exactly the script: `|| true`, `; exit 0` or an echo would mention it and gate nothing.
      bad << "#{job}: the #{script} step must run exactly #{script}" unless s["run"].to_s.strip == script
      bad << "#{job}: the #{script} step must gate (no continue-on-error)" if must_gate && s.key?("continue-on-error") && s["continue-on-error"] != false
      bad << "#{job}: the #{script} step must not be conditional (no if:)" if s.key?("if")
      bad << "#{job}: the #{script} step needs shell: #{shell}" if shell && s["shell"] != shell
    end
  end
  t = y.dig("jobs", "test", "timeout-minutes")
  bad << "test: needs timeout-minutes, a whole number from 1 to 60" unless t.is_a?(Integer) && t >= 1 && t <= 60
  abort("ci.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml
echo "ok: workflows parse and carry the required steps"
