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
# The tap job writes the whole formula from packaging/ (so depends_on changes reach the tap),
# not mislav/bump-homebrew-formula-action, which changed only url and sha256.
grep -q 'scripts/render-formula.sh "\$TAG" "\$SHA256"' $r || { echo "tap job must render the formula with scripts/render-formula.sh"; exit 1; }
if grep -q 'uses: mislav/bump-homebrew-formula-action' $r; then echo "tap job must not use the url-only bump action"; exit 1; fi
grep -q 'refusing to move the tap from' $r || { echo "tap job must refuse a downgrade"; exit 1; }
grep -q "!contains(github.ref_name, '-')" $r || { echo "tap job must skip prerelease tags"; exit 1; }
grep -q "cannot read the tap's current version" $r || { echo "tap job must fail on an unreadable tap version"; exit 1; }
grep -q 'xcrun notarytool submit' $r || { echo "release.yml does not notarize"; exit 1; }
grep -q 'softprops/action-gh-release@v2' $r || { echo "release action not pinned to v2"; exit 1; }
grep -q 'github.com/all-caps-dev/homebrew-tap.git' $r || { echo "wrong tap"; exit 1; }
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
for s in check-license check-workflows check-readme check-plugin check-mcp check-mask; do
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
  gate = "${{ !cancelled() && (needs.changes.result != \x27success\x27 || needs.changes.outputs.code != \x27false\x27) }}"
  bad << "test: must need the changes job" unless y.dig("jobs", "test", "needs") == "changes"
  ch = y.dig("jobs", "changes")
  if ch.nil?
    bad << "changes: job missing"
  else
    run = (ch["steps"] || []).map { |s| s["run"].to_s }.join("\n")
    bad << "changes: must classify with scripts/ci-changes.sh" unless run.include?("scripts/ci-changes.sh")
    bad << "changes: must not continue on error (test runs when changes fails)" if ch.key?("continue-on-error")
  end
  bad << "ios-core: runs from ios-core.yml now, not ci.yml (CHE-182)" if y.dig("jobs", "ios-core")
  # The Catalyst guard needs no Xcode, so it stays on every PR now that ios-core runs after merge.
  ck = (y.dig("jobs", "checks", "steps") || []).map { |s| s["run"].to_s.strip }
  bad << "checks: must run scripts/check-no-canimport-appkit.sh" unless ck.include?("scripts/check-no-canimport-appkit.sh")
  { "test" => nil, "windows-core" => "bash" }.each do |job, shell|
    j = y.dig("jobs", job)
    if j.nil? then bad << "#{job}: job missing"; next; end
    must_gate = gating.include?(job)
    bad << "#{job}: job-level continue-on-error" if must_gate && j.key?("continue-on-error") && j["continue-on-error"] != false
    # CHE-182: `test` may skip only on the docs-only gate, which fails open when `changes` fails.
    allowed_if = job == "test" ? gate : nil
    # `test` must carry the gate exactly: with `needs: changes` and no if:, a failed `changes` would skip it.
    bad << "#{job}: job-level if: (the job could be skipped)" if must_gate && (allowed_if ? j["if"] != allowed_if : j.key?("if"))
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
# CHE-226: the slowest macOS suites run in the test-slow-* jobs, one suite each, and `test` skips
# exactly those suites. A suite in one list but not the other would run twice or not at all; each
# test-slow job gates like `test` (same docs-only if:, no continue-on-error) and has a time limit.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  gate = "${{ !cancelled() && (needs.changes.result != \x27success\x27 || needs.changes.outputs.code != \x27false\x27) }}"
  jobs = (y["jobs"] || {}).select { |k, _| k.start_with?("test-slow") }
  bad << "test-slow-*: no such jobs" if jobs.empty?
  suites = []
  jobs.each do |name, j|
    bad << "#{name}: must not be a matrix (a skipped matrix job reports under the unexpanded name)" if j.key?("strategy")
    bad << "#{name}: must need the changes job" unless j["needs"] == "changes"
    bad << "#{name}: job-level if: must be the docs-only gate of test" unless j["if"] == gate
    bad << "#{name}: job-level continue-on-error" if j.key?("continue-on-error") && j["continue-on-error"] != false
    t = j["timeout-minutes"]
    bad << "#{name}: needs timeout-minutes, a whole number from 1 to 60" unless t.is_a?(Integer) && t >= 1 && t <= 60
    runs = (j["steps"] || []).select { |s| s["run"].to_s.include?("swift test") }
    m = runs.size == 1 && runs[0]["run"].to_s.strip.match(/\Aswift test --filter "CheapshotCoreTests\\\.([A-Za-z0-9_]+)\/"\z/)
    if m then suites << m[1] else bad << "#{name}: needs exactly one step that runs swift test --filter \"CheapshotCoreTests\\.<Suite>/\"" end
    runs.each do |s|
      bad << "#{name}: the swift test step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false)
    end
  end
  bad << "test-slow-*: each suite once" unless suites.uniq.size == suites.size
  unless suites.empty?
    # The same set in any order: the skip alternation need not follow the job order.
    skip = "swift test --skip \x27CheapshotCoreTests\\.(#{suites.join("|")})/\x27"
    tr = (y.dig("jobs", "test", "steps") || []).select { |s| s["run"].to_s.include?("swift test") }
    sm = tr.size == 1 && tr[0]["run"].to_s.strip.match(/\Aswift test --skip \x27CheapshotCoreTests\\\.\(([A-Za-z0-9_|]+)\)\/\x27\z/)
    bad << "test: needs exactly one swift test step, and it must skip the test-slow suites: #{skip}" unless sm && sm[1].split("|").sort == suites.sort
  end
  abort("ci.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml
# CHE-182: ios-core runs after merge, daily and by hand, never on pull requests.
i=.github/workflows/ios-core.yml
test -f $i || { echo "$i missing"; exit 1; }
ruby -ryaml -e '
  y = YAML.load_file(ARGV[0])
  on = y["on"] || y[true]
  bad = []
  bad << "must not run on pull_request" if on.key?("pull_request") || on.key?("pull_request_target")
  bad << "must run on push to main" unless on.dig("push", "branches") == ["main"]
  bad << "needs a schedule" unless on["schedule"].is_a?(Array) && !on["schedule"].empty?
  bad << "needs workflow_dispatch" unless on.key?("workflow_dispatch")
  steps = (y.dig("jobs", "ios-core", "steps") || []).map { |s| s["run"].to_s }
  bad << "must run scripts/check-ios-core.sh" unless steps.include?("scripts/check-ios-core.sh")
  bad << "must run the check-ios-core self-test" unless steps.include?("sh scripts/test-check-ios-core.sh")
  bad << "ios-core job needs timeout-minutes" unless y.dig("jobs", "ios-core", "timeout-minutes").is_a?(Integer)
  abort("ios-core.yml: " + bad.join("; ")) unless bad.empty?
' $i
sh scripts/test-ci-changes.sh
echo "ok: workflows parse and carry the required steps"
