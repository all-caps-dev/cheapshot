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
# CHE-734: a pushed v* tag must match cheapshotBaseVersion before the build, so the binary cannot
# report a release number the tag does not name. The step must gate and come before `make build check`.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  st = y.dig("jobs", "release", "steps") || []
  ci = st.index { |s| s["run"].to_s.include?("cheapshotBaseVersion") }
  bi = st.index { |s| s["run"].to_s.strip == "make build check" }
  bad << "no step reads cheapshotBaseVersion (CHE-734)" unless ci
  bad << "the cheapshotBaseVersion check must come before the build (CHE-734)" if ci && bi && ci > bi
  bad << "no make build check step" unless bi
  if ci
    bad << "the cheapshotBaseVersion check must read TAG from github.ref_name (CHE-734)" unless st[ci].dig("env", "TAG") == "${{ github.ref_name }}"
    # Run the step itself, the way Actions runs it (bash -eo pipefail), against a scratch
    # Version.swift: the real base must pass with its own tag, and each mismatch must fail.
    require "tmpdir"
    real = File.read("Sources/CheapshotCore/Version.swift")[/^public let cheapshotBaseVersion = "([^"]*)"/, 1]
    bad << "cannot read cheapshotBaseVersion from Sources/CheapshotCore/Version.swift (CHE-734)" unless real
    cases = [["0.7.0", "v0.7.0", true], ["0.7.0", "v0.7.0-rc1", true], ["0.7.0-dev", "v0.7.0-rc1", true],
             ["0.7.0-rc1", "v0.7.0-rc1", true], ["0.7.0", "v0.7.1", false], ["0.7.0", "v0.7.1-rc1", false],
             ["0.7.0-rc1", "v0.7.0", false], ["0.7.0-rc1", "v0.7.0-rc2", false], ["0.7.0", "v0.7.0-", false],
             ["0.7.0-dev", "v0.7.0", false]]
    cases << [real, "v" + real, true] if real
    cases.each do |base, tag, pass|
      Dir.mktmpdir do |d|
        Dir.mkdir(File.join(d, "Sources")); Dir.mkdir(File.join(d, "Sources", "CheapshotCore"))
        File.write(File.join(d, "Sources", "CheapshotCore", "Version.swift"),
                   (base == real ? File.read("Sources/CheapshotCore/Version.swift") : "public let cheapshotBaseVersion = \"#{base}\"\n"))
        got = system({ "TAG" => tag }, "bash", "-eo", "pipefail", "-c", st[ci]["run"].to_s, chdir: d, out: File::NULL, err: File::NULL)
        bad << "the tag check #{pass ? "rejects" : "accepts"} tag #{tag} with base #{base} (CHE-734)" unless got == pass
      end
    end
    bad << "the cheapshotBaseVersion check must gate (no continue-on-error, no if:) (CHE-734)" if st[ci].key?("if") || (st[ci].key?("continue-on-error") && st[ci]["continue-on-error"] != false)
  end
  abort("release.yml: " + bad.join("; ")) unless bad.empty?
' $r
p=.github/workflows/pages.yml
test -f $p || { echo "$p missing"; exit 1; }
grep -q 'withastro/action@v6' $p || { echo "pages.yml must use withastro/action@v6"; exit 1; }
grep -q 'actions/deploy-pages@v5' $p || { echo "pages.yml must use deploy-pages@v5"; exit 1; }
grep -q "path: ./site" $p || { echo "pages.yml must point withastro/action at ./site"; exit 1; }
grep -q "'site/\*\*'" $p || { echo "pages.yml must include site/** in its paths"; exit 1; }
grep -q 'check-site.sh' $p || { echo "pages.yml must gate the deploy on scripts/check-site.sh"; exit 1; }
# A pull request that touches the site runs the check and never builds for or deploys to Pages, and
# deploying runs share one concurrency group that lets a deploy finish.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  on = y["on"] || y[true] # YAML 1.1 reads the bare key `on` as true
  bad = []
  bad << "pull_request paths must equal the push paths" unless on.dig("push", "paths") && on.dig("pull_request", "paths") == on.dig("push", "paths")
  bad << "the check job must run on pull requests" if y.dig("jobs", "check").key?("if")
  %w[build deploy].each do |j|
    bad << "#{j} must skip pull requests" unless y.dig("jobs", j, "if") == "github.event_name != \x27pull_request\x27"
  end
  pr = "github.event_name == \x27pull_request\x27"
  bad << "deploys must share one concurrency group" unless y.dig("concurrency", "group") == "pages-${{ #{pr} && github.ref || \x27deploy\x27 }}"
  bad << "a running deploy must not be cancelled" unless y.dig("concurrency", "cancel-in-progress") == "${{ #{pr} }}"
  bad << "pull requests must not get Pages write rights" unless y["permissions"] == { "contents" => "read" } && !y.dig("jobs", "check").key?("permissions")
  abort("pages.yml: " + bad.join("; ")) unless bad.empty?
' $p
grep -q 'scripts/check-formula.sh' .github/workflows/ci.yml || { echo "ci.yml lacks scripts/check-formula.sh"; exit 1; }
for s in check-license check-workflows check-readme check-codex-doc check-plugin check-codex-plugin check-mcp check-mask check-antigravity-plugin check-plugin-pin-bump test-check-plugin-pin-bump; do
  grep -q "scripts/$s.sh" .github/workflows/ci.yml || { echo "ci.yml lacks scripts/$s.sh"; exit 1; }
done
# The lockf cases of test-check-vision-disk.sh run only on macOS; test-core runs them (CHE-393).
ruby -ryaml -e 'y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end; st = y.dig("jobs", "test-core", "steps") || []; exit(st.any? { |x| x["run"].to_s.include?("scripts/test-check-vision-disk.sh") } ? 0 : 1)' .github/workflows/ci.yml || { echo "ci.yml: test-core must run scripts/test-check-vision-disk.sh (its lockf cases skip on Linux)"; exit 1; }
grep -q "^  plugin-and-mcp:" .github/workflows/ci.yml || { echo "ci.yml lacks the plugin-and-mcp job"; exit 1; }
grep -q "cache-dependency-path: mcp/package-lock.json" .github/workflows/ci.yml || { echo "plugin-and-mcp job must cache npm against mcp/package-lock.json"; exit 1; }
n=.github/workflows/npm-publish.yml
test -f $n || { echo "$n missing"; exit 1; }
grep -q "tags: \['mcp-v\*'\]" $n || { echo "npm-publish.yml must trigger on mcp-v* tags only"; exit 1; }
grep -q 'id-token: write' $n || { echo "npm-publish.yml needs id-token: write for trusted publishing"; exit 1; }
grep -q 'npm publish --provenance' $n || { echo "npm-publish.yml must publish with --provenance"; exit 1; }
grep -q 'runs-on: ubuntu-latest' $n || { echo "npm-publish.yml must run on a GitHub-hosted runner"; exit 1; }
if grep -q 'NODE_AUTH_TOKEN\|NPM_TOKEN' $n; then echo "npm-publish.yml must not use a stored npm token"; exit 1; fi
# CHE-136: the redact engine's per-suite floors run in the macOS test-portable job (gating) and in the
# windows-core job in windows-weekly.yml (gating too, both in the `gating` list below). A step with
# continue-on-error, an if: (on the step or the job) or extra shell around the script does not gate. CHE-135: test-core and
# test-portable have time limits, so a hung test cannot hold the runner for the 6-hour default.
# test-portable runs the script with --log on its Portable tests step's output (its only swift test
# step), after that step, so the 11 suites run once on macOS, not twice; windows-core
# runs it bare. --log counts each suite by class name across the whole run, so no other test target
# may declare a class with a redact-portable floor file's name.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  # windows-core lives in windows-weekly.yml (weekly and by hand, 2026-12-12), test-portable in ci.yml.
  w = begin; YAML.load_file(ARGV[1], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[1]); end
  script = "scripts/check-redact-portable-tests.sh"
  gating = %w[test-portable windows-core]
  bad = []
  gate = "${{ !cancelled() && (needs.changes.result != \x27success\x27 || needs.changes.outputs.code != \x27false\x27) }}"
  %w[test-core test-portable].each { |n| bad << "#{n}: must need the changes job" unless y.dig("jobs", n, "needs") == "changes" }
  # test-core left the floors loop below with its portable step, so its job-level gate is checked
  # here: exactly the docs-only if:, no continue-on-error. It must not run the floors script either:
  # bare, that reruns the 11 suites test-portable already ran.
  tc = y.dig("jobs", "test-core") || {}
  bad << "test-core: job-level if: must be exactly the docs-only gate" unless tc["if"] == gate
  bad << "test-core: job-level continue-on-error" if tc.key?("continue-on-error") && tc["continue-on-error"] != false
  bad << "test-core: must not run #{script} (test-portable runs it on its own log)" if (tc["steps"] || []).any? { |s| s["run"].to_s.include?(script) }
  ch = y.dig("jobs", "changes")
  if ch.nil?
    bad << "changes: job missing"
  else
    run = (ch["steps"] || []).map { |s| s["run"].to_s }.join("\n")
    bad << "changes: must classify with scripts/ci-changes.sh" unless run.include?("scripts/ci-changes.sh")
    bad << "changes: must not continue on error (test runs when changes fails)" if ch.key?("continue-on-error")
  end
  bad << "ios-core: runs from ios-core.yml now, not ci.yml (CHE-182)" if y.dig("jobs", "ios-core")
  # The Catalyst guard needs no Xcode, so it stays on every PR now that ios-core runs only daily and by hand.
  ck = (y.dig("jobs", "checks", "steps") || []).map { |s| s["run"].to_s.strip }
  bad << "checks: must run scripts/check-no-canimport-appkit.sh" unless ck.include?("scripts/check-no-canimport-appkit.sh")
  want_run = { "test-portable" => "#{script} --log \"$RUNNER_TEMP/swift-test.log\"", "windows-core" => script }
  { "test-portable" => nil, "windows-core" => "bash" }.each do |job, shell|
    j = (job == "windows-core" ? w : y).dig("jobs", job)
    if j.nil? then bad << "#{job}: job missing"; next; end
    must_gate = gating.include?(job)
    bad << "#{job}: job-level continue-on-error" if must_gate && j.key?("continue-on-error") && j["continue-on-error"] != false
    # CHE-182: test-portable may skip only on the docs-only gate, which fails open when `changes` fails.
    allowed_if = job == "test-portable" ? gate : nil
    # test-portable must carry the gate exactly: with `needs: changes` and no if:, a failed `changes` would skip it.
    bad << "#{job}: job-level if: (the job could be skipped)" if must_gate && (allowed_if ? j["if"] != allowed_if : j.key?("if"))
    steps = (j["steps"] || []).select { |s| s["run"].to_s.include?(script) }
    bad << "#{job}: no step runs #{script}" if steps.empty?
    steps.each do |s|
      # Exactly the script: `|| true`, `; exit 0` or an echo would mention it and gate nothing.
      bad << "#{job}: the #{script} step must run exactly #{want_run[job]}" unless s["run"].to_s.strip == want_run[job]
      bad << "#{job}: the #{script} step must gate (no continue-on-error)" if must_gate && s.key?("continue-on-error") && s["continue-on-error"] != false
      bad << "#{job}: the #{script} step must not be conditional (no if:)" if s.key?("if")
      bad << "#{job}: the #{script} step needs shell: #{shell}" if shell && s["shell"] != shell
    end
  end
  tcs = y.dig("jobs", "test-portable", "steps") || []
  ti = tcs.index { |s| s["run"].to_s.include?("swift test") }
  fi = tcs.index { |s| s["run"].to_s.include?(script) }
  bad << "test-portable: the #{script} step must come after the swift test step whose log it reads" unless ti && fi && ti < fi
  # The floors step reads that log, so the swift test step must gate too.
  if ti
    bad << "test-portable: the swift test step must gate (no continue-on-error)" if tcs[ti].key?("continue-on-error") && tcs[ti]["continue-on-error"] != false
    bad << "test-portable: the swift test step must not be conditional (no if:)" if tcs[ti].key?("if")
    # Checked here as well as in the CHE-226 block, which skips itself when no test-slow job exists.
    bad << "test-portable: the swift test step needs shell: bash (pipefail through tee)" unless tcs[ti]["shell"] == "bash"
    bad << "test-portable: the swift test step must end 2>&1 | tee \"$RUNNER_TEMP/swift-test.log\"" unless tcs[ti]["run"].to_s.strip.end_with?(" 2>&1 | tee \"$RUNNER_TEMP/swift-test.log\"")
  end
  # Up to 90 since CHE-730: test-core may wait for the Vision lock behind the test steps on two other runners.
  # test-portable takes no lock, so up to 60.
  { "test-core" => 90, "test-portable" => 60 }.each do |n, max|
    t = y.dig("jobs", n, "timeout-minutes")
    bad << "#{n}: needs timeout-minutes, a whole number from 1 to #{max}" unless t.is_a?(Integer) && t >= 1 && t <= max
  end
  others = Dir.glob("Tests/**/*.swift").reject { |f| f.start_with?("Tests/CheapshotPortableTests/") }
  Dir.children("scripts/test-floors/redact-portable").reject { |f| f.start_with?(".") }.each do |suite|
    dup = others.select { |f| File.read(f, encoding: "UTF-8").scrub.match?(/\bclass\s+#{Regexp.escape(suite)}\b/) }
    bad << "#{suite}: also declared in #{dup.join(", ")}; check-redact-portable-tests.sh --log would count that class too" unless dup.empty?
  end
  abort("ci.yml, windows-weekly.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml .github/workflows/windows-weekly.yml
# CHE-226: the slowest macOS suites run in the test-slow-* jobs, one suite each, and test-core
# skips exactly those suites. A suite in one list but not the other would run twice or not at all;
# each test-slow job gates like test-core (same docs-only if:, no continue-on-error), has a time
# limit, and runs its suite through scripts/run-slow-suite.sh with a floor, because a bare
# `swift test --filter` passes with no tests when the suite is renamed or compiled out. The floor
# is scripts/test-floors/slow/<Suite> (CHE-389), read by the script and by check-ios-core.sh
# --suite, so no step may carry its own number, and every floor file needs its job.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  gate = "${{ !cancelled() && (needs.changes.result != \x27success\x27 || needs.changes.outputs.code != \x27false\x27) }}"
  jobs = (y["jobs"] || {}).select { |k, _| k.start_with?("test-slow") }
  limit = y.dig("jobs", "checks", "timeout-minutes")
  bad << "checks: slow jobs wait here, require a timeout of 1 to 15 minutes" unless limit.is_a?(Integer) && limit.between?(1, 15)
  bad << "test-slow-*: no such jobs" if jobs.empty?
  suites = []
  jobs.each do |name, j|
    bad << "#{name}: must not be a matrix (a skipped matrix job reports under the unexpanded name)" if j.key?("strategy")
    expected = %w[test-slow-banding test-slow-redact].include?(name) ? %w[changes checks] : "changes"
    bad << "#{name}: expected needs #{expected.inspect}" unless j["needs"] == expected
    bad << "#{name}: job-level if: must be the docs-only gate of test-core" unless j["if"] == gate
    bad << "#{name}: job-level continue-on-error" if j.key?("continue-on-error") && j["continue-on-error"] != false
    t = j["timeout-minutes"]
    bad << "#{name}: needs timeout-minutes, a whole number from 1 to 60" unless t.is_a?(Integer) && t >= 1 && t <= 60
    st = j["steps"] || []
    bad << "#{name}: must not run swift test directly (use scripts/run-slow-suite.sh)" if st.any? { |s| s["run"].to_s.include?("swift test") }
    runs = st.select { |s| s["run"].to_s.include?("run-slow-suite.sh") }
    m = runs.size == 1 && runs[0]["run"].to_s.strip.match(/\Ascripts\/run-slow-suite\.sh ([A-Za-z0-9_]+)\z/)
    if m then suites << m[1] else bad << "#{name}: needs exactly one step that runs exactly scripts/run-slow-suite.sh <Suite>, with its floor in scripts/test-floors/slow/<Suite>" end
    bad << "#{name}: no floor file scripts/test-floors/slow/#{m[1]}" if m && !File.file?("scripts/test-floors/slow/#{m[1]}")
    runs.each do |s|
      bad << "#{name}: the run-slow-suite.sh step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false)
    end
  end
  bad << "test-slow-*: each suite once" unless suites.uniq.size == suites.size
  # test-core, test-portable and the test-slow jobs share one runner choice: macos-latest, or MACOS_RUNNER with
  # pull requests from forks kept on macos-latest. A same-repo edit that drops the fork clause from
  # one job fails here; a fork PR can still edit this file and ci.yml (CHE-485).
  # Keep the optional Vision pool behind both the fork guard and the MACOS_RUNNER switch.
  guarded = "${{ fromJSON((github.event_name != \x27pull_request\x27 || github.event.pull_request.head.repo.full_name == github.repository) && vars.MACOS_RUNNER && (vars.MACOS_VISION_RUNNER || vars.MACOS_RUNNER) || \x27\"macos-latest\"\x27) }}"
  (["test-core", "test-portable"] + jobs.keys).each do |name|
    ro = y.dig("jobs", name, "runs-on")
    bad << "#{name}: runs-on must be macos-latest or the guarded MACOS_RUNNER expression of the test-slow jobs" unless ["macos-latest", guarded].include?(ro)
  end
  bad << "test-core, test-portable and test-slow-*: must all use the same runs-on" unless (["test-core", "test-portable"] + jobs.keys).map { |n| y.dig("jobs", n, "runs-on") }.uniq.size == 1
  # check-formula.sh may skip brew style only when CHEAPSHOT_BREW_STYLE_OPTIONAL is true: it must be
  # set nowhere but on steps, always to the self-hosted test, and on test-core\x27s formula step.
  opt = "${{ runner.environment == \x27self-hosted\x27 }}"
  bad << "CHEAPSHOT_BREW_STYLE_OPTIONAL: set it on steps only, not workflow-wide" if (y["env"] || {}).key?("CHEAPSHOT_BREW_STYLE_OPTIONAL")
  (y["jobs"] || {}).each do |jn, j|
    bad << "#{jn}: CHEAPSHOT_BREW_STYLE_OPTIONAL: set it on steps only, not job-wide" if (j["env"] || {}).key?("CHEAPSHOT_BREW_STYLE_OPTIONAL")
    (j["steps"] || []).each do |st|
      e = st["env"] || {}
      bad << "#{jn}: CHEAPSHOT_BREW_STYLE_OPTIONAL must be #{opt}" if e.key?("CHEAPSHOT_BREW_STYLE_OPTIONAL") && e["CHEAPSHOT_BREW_STYLE_OPTIONAL"] != opt
    end
  end
  fs = (y.dig("jobs", "test-core", "steps") || []).select { |st| st["run"].to_s.include?("scripts/check-formula.sh") }
  bad << "test-core: the scripts/check-formula.sh step must set CHEAPSHOT_BREW_STYLE_OPTIONAL: #{opt}" unless fs.size == 1 && fs[0].dig("env", "CHEAPSHOT_BREW_STYLE_OPTIONAL") == opt
  # CHE-730: test-core\x27s locked swift test step and each test-slow run-slow-suite.sh step name the
  # Vision lock for scripts/vision-lock.sh in step env (the runner context is not allowed in job env),
  # set only on a self-hosted runner, so those steps run one at a time on the mini. run-slow-suite.sh
  # takes it for the test-slow jobs; the skip check below wants test-core\x27s vision-lock.sh prefix.
  # Suites in lockfree make no Vision call (MaskDifferentialTests reads through a scripted OCR
  # source only), so their step must not name the lock: holding it there only made the other
  # jobs wait.
  vl = "${{ runner.environment == \x27self-hosted\x27 && \x27/Users/Shared/cheapshot-vision.lock\x27 || \x27\x27 }}"
  lockfree = %w[MaskDifferentialTests]
  # The claim, checked in the source (bot review on #376): with comments dropped, a lock-free suite
  # never names OCRSource.vision or OCR.recognize*, and every mask, scan or findBoxes call passes
  # ocr: inside its own parentheses (without it, Masker.mask, scan and findBoxes default to .vision).
  lockfree.each do |f|
    src = File.readlines("Tests/CheapshotCoreTests/#{f}.swift").map { |l| l.sub(%r{//.*}, "") }.join
    bad << "#{f}: names OCRSource.vision or OCR.recognize, so it may call Vision outside the lock" if src.match?(/\.vision\b|OCR\.recognize/)
    src.scan(/(?:\.mask|\bscan|findBoxes)(?<args>\((?:[^()]|\g<args>)*\))/) { bad << "#{f}: a mask, scan or findBoxes call without ocr:, which defaults to Vision" unless $~[:args].include?("ocr:") }
  end
  (["test-core"] + jobs.keys).each do |name|
    j = y.dig("jobs", name) || {}
    bad << "#{name}: CHEAPSHOT_VISION_LOCK: set it on steps only, not job-wide (runner context)" if (j["env"] || {}).key?("CHEAPSHOT_VISION_LOCK")
    want = name == "test-core" ? "scripts/vision-lock.sh swift test" : "run-slow-suite.sh"
    st = (j["steps"] || []).select { |s| s["run"].to_s.include?(want) }
    free = name != "test-core" && st.size == 1 && lockfree.any? { |f| st[0]["run"].to_s.strip == "scripts/run-slow-suite.sh #{f}" }
    if free
      bad << "#{name}: the #{want} step must not set CHEAPSHOT_VISION_LOCK (its suite makes no Vision call)" if (st[0]["env"] || {}).key?("CHEAPSHOT_VISION_LOCK")
    else
      bad << "#{name}: the #{want} step needs env CHEAPSHOT_VISION_LOCK: #{vl} (CHE-730)" unless st.size == 1 && st[0].dig("env", "CHEAPSHOT_VISION_LOCK") == vl
    end
  end
  # test-portable runs only CheapshotPortableTests, which cannot call Vision, so nothing in it may
  # take the lock: holding it there would make the locked jobs wait for no reason.
  tp = y.dig("jobs", "test-portable") || {}
  bad << "test-portable: must not set CHEAPSHOT_VISION_LOCK (its tests make no Vision call)" if (tp["env"] || {}).key?("CHEAPSHOT_VISION_LOCK") || (tp["steps"] || []).any? { |s| (s["env"] || {}).key?("CHEAPSHOT_VISION_LOCK") }
  bad << "test-portable: must not run scripts/vision-lock.sh or run-slow-suite.sh" if (tp["steps"] || []).any? { |s| s["run"].to_s.match?(/vision-lock\.sh|run-slow-suite\.sh/) }
  # Comment lines do not count, and the wrapper must stay executable: the steps run it by path.
  rs = File.readlines("scripts/run-slow-suite.sh").reject { |l| l.lstrip.start_with?("#") }.join
  bad << "run-slow-suite.sh must run swift test through scripts/vision-lock.sh (CHE-730)" unless rs.include?("scripts/vision-lock.sh swift test")
  bad << "scripts/vision-lock.sh must be executable (CHE-730)" unless File.executable?("scripts/vision-lock.sh")
  # A waiter must give up (lockf -t): the waiter of a cancelled job can outlive it (CHE-730).
  vw = File.readlines("scripts/vision-lock.sh").reject { |l| l.lstrip.start_with?("#") }.join
  bad << "scripts/vision-lock.sh must bound the wait with lockf -t (CHE-730)" unless vw.include?("/usr/bin/lockf -k -t ")
  files = Dir.glob("scripts/test-floors/slow/*").map { |f| File.basename(f) }
  bad << "test-slow-*: no job for floor files #{(files - suites).sort.join(", ")} in scripts/test-floors/slow" unless (files - suites).empty?
  unless suites.empty?
    # Two swift test steps in two jobs, which together run every test once: the portable target
    # in test-portable, outside the lock (the tee saves the log check-redact-portable-tests.sh --log
    # reads, and shell: bash adds pipefail, without which the exit status of tee would hide a failing
    # swift test), and everything else but the test-slow suites in test-core, under the lock. The
    # skip alternation is the same set in any order: it need not follow the job order.
    port = "swift test --filter \x27CheapshotPortableTests\\.\x27 2>&1 | tee \"$RUNNER_TEMP/swift-test.log\""
    skip = "scripts/vision-lock.sh swift test --skip \x27CheapshotPortableTests\\.\x27 --skip \x27CheapshotCoreTests\\.(#{suites.join("|")})/\x27"
    pr = (y.dig("jobs", "test-portable", "steps") || []).select { |s| s["run"].to_s.include?("swift test") }
    bad << "test-portable: needs exactly one swift test step, and it must run exactly #{port}" unless pr.size == 1 && pr[0]["run"].to_s.strip == port
    bad << "test-portable: the swift test step needs shell: bash (pipefail through tee)" unless pr.size == 1 && pr[0]["shell"] == "bash"
    pr.each do |s|
      bad << "test-portable: a swift test step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false)
    end
    tr = (y.dig("jobs", "test-core", "steps") || []).select { |s| s["run"].to_s.include?("swift test") }
    bad << "test-core: needs exactly one swift test step: #{skip} (the portable target runs in test-portable)" unless tr.size == 1
    sm = tr.size == 1 && tr[0]["run"].to_s.strip.match(/\Ascripts\/vision-lock\.sh swift test --skip \x27CheapshotPortableTests\\\.\x27 --skip \x27CheapshotCoreTests\\\.\(([A-Za-z0-9_|]+)\)\/\x27\z/)
    bad << "test-core: the swift test step must skip the portable target and the test-slow suites: #{skip}" unless sm && sm[1].split("|").sort == suites.sort
    tr.each do |s|
      bad << "test-core: a swift test step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false)
    end
  end
  abort("ci.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml
# A push to main may skip the macOS test jobs only through scripts/ci-same-tree.sh, which looks
# for a green pull request run of the same tree. The step that runs it must be limited to pushes to
# main (so a tag, manual or scheduled trigger added to ci.yml later still runs in full), must name
# in JOBS exactly the jobs that carry the docs-only gate (each must have succeeded in the pull
# request run, since code=false skips them all), and the job may hold read permissions only. Both
# steps that write code= are compared whole, and the step's env by its keys, so a second
# `echo code=false`, a test clock or a longer age limit cannot slip in beside the script.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  gate = "${{ !cancelled() && (needs.changes.result != \x27success\x27 || needs.changes.outputs.code != \x27false\x27) }}"
  on = y["on"] || y[true]
  bad << "triggers must be exactly push and pull_request (a tag, manual or scheduled run belongs in a workflow that always runs in full)" unless on.is_a?(Hash) && on.keys.map(&:to_s).sort == %w[pull_request push]
  bad << "push must be limited to branches: [main]" unless on.is_a?(Hash) && on.dig("push", "branches") == ["main"] && !on["push"].key?("tags")
  ch = y.dig("jobs", "changes") || {}
  bad << "changes: permissions must be exactly contents, actions and pull-requests, all read" unless ch["permissions"] == { "contents" => "read", "actions" => "read", "pull-requests" => "read" }
  bad << "changes: outputs.code must be ${{ steps.same-tree.outputs.code || steps.classify.outputs.code }}" unless ch.dig("outputs", "code") == "${{ steps.same-tree.outputs.code || steps.classify.outputs.code }}"
  bad << "changes: outputs.reused_run must be ${{ steps.same-tree.outputs.reused_run }}" unless ch.dig("outputs", "reused_run") == "${{ steps.same-tree.outputs.reused_run }}"
  st = (ch["steps"] || []).select { |s| s["run"].to_s.include?("ci-same-tree.sh") }
  if st.size == 1
    s = st[0]
    bad << "changes: the ci-same-tree.sh step needs id: same-tree" unless s["id"] == "same-tree"
    bad << "changes: the ci-same-tree.sh step must run only on a push to main" unless s["if"] == "${{ github.event_name == \x27push\x27 && github.ref == \x27refs/heads/main\x27 }}"
    bad << "changes: the ci-same-tree.sh step must not continue on error" if s.key?("continue-on-error")
    want_run = "scripts/ci-same-tree.sh | tee -a \"$GITHUB_OUTPUT\"\nrun=$(sed -n \x27s/^reused_run=//p\x27 \"$GITHUB_OUTPUT\" | tail -n 1)\nif [ -n \"$run\" ]; then\n  echo \"::notice title=macOS tests not repeated::A green pull request run tested this exact tree: $run\"\n  echo \"The macOS test jobs were skipped: a green pull request run already tested this exact tree. Run relied on: $run\" >> \"$GITHUB_STEP_SUMMARY\"\nfi\n"
    bad << "changes: the ci-same-tree.sh step must run exactly the script, then the notice and summary lines" unless s["run"].to_s == want_run
    bad << "changes: the ci-same-tree.sh step env must be exactly GH_TOKEN, BEFORE and JOBS" unless (s["env"] || {}).keys.sort == %w[BEFORE GH_TOKEN JOBS]
    bad << "changes: the ci-same-tree.sh step needs env BEFORE: ${{ github.event.before }}" unless s.dig("env", "BEFORE") == "${{ github.event.before }}"
    bad << "changes: the ci-same-tree.sh step needs env GH_TOKEN: ${{ github.token }}" unless s.dig("env", "GH_TOKEN") == "${{ github.token }}"
    gated = (y["jobs"] || {}).select { |_, j| j["if"] == gate }.keys
    named = s.dig("env", "JOBS").to_s.split
    bad << "changes: JOBS (#{named.sort.join(", ")}) must name exactly the jobs with the docs-only gate (#{gated.sort.join(", ")})" unless named.sort == gated.sort && named.uniq.size == named.size
  else
    bad << "changes: needs exactly one step that runs scripts/ci-same-tree.sh"
  end
  # The script reads these from the environment; only the step above may set any, and it sets none.
  knobs = %w[MAX_AGE_DAYS CI_SAME_TREE_NOW CI_SAME_TREE_WAIT JOBS BEFORE GITHUB_RUN_ATTEMPT]
  bad << "workflow env must not set #{knobs.join(", ")}" unless ((y["env"] || {}).keys & knobs).empty?
  bad << "changes: job env must not set #{knobs.join(", ")}" unless ((ch["env"] || {}).keys & knobs).empty?
  bad << "changes: must not set defaults, a container or services" if %w[defaults container services].any? { |k| ch.key?(k) }
  # The script compares the pushed commit with its parent, so the checkout needs both.
  co = (ch["steps"] || []).select { |x| x["uses"].to_s.start_with?("actions/checkout@") }
  bad << "changes: needs one checkout with fetch-depth: 2" unless co.size == 1 && co[0].dig("with", "fetch-depth") == 2
  # No other step may write code=false for a push: ci-changes.sh runs on pull requests only.
  want_cl = "if [ \"$EVENT\" = pull_request ] && git rev-parse -q --verify HEAD^2 >/dev/null; then\n  git -c core.quotepath=false diff --name-only --no-renames HEAD^1 HEAD | tee /dev/stderr | scripts/ci-changes.sh >> \"$GITHUB_OUTPUT\"\nelse\n  echo code=true >> \"$GITHUB_OUTPUT\"\nfi\n"
  cl = (ch["steps"] || []).select { |x| x["id"] == "classify" }
  bad << "changes: the classify step must run exactly ci-changes.sh on a pull request, else echo code=true" unless cl.size == 1 && cl[0]["run"].to_s == want_cl && cl[0]["env"] == { "EVENT" => "${{ github.event_name }}" } && !cl[0].key?("if")
  bad << "changes: only the checkout, classify and same-tree steps (a further step could write an output)" unless (ch["steps"] || []).size == 3
  bad << "scripts/ci-same-tree.sh must be executable" unless File.executable?("scripts/ci-same-tree.sh")
  abort("ci.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml
# The mask end-to-end check (scripts/check-mask.sh) runs in test-mask-e2e only, on the runner choice
# of test-core, under the Vision lock, on the page test-mask-render draws on ubuntu-latest: headless
# Chrome crashes on the mini's self-hosted runners, which have no GUI session. Both gate like
# test-core (same docs-only if:, no continue-on-error), and test-mask-e2e builds the binary it checks.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  gate = "${{ !cancelled() && (needs.changes.result != \x27success\x27 || needs.changes.outputs.code != \x27false\x27) }}"
  (y["jobs"] || {}).each do |jn, j|
    next if jn == "test-mask-e2e"
    bad << "#{jn}: scripts/check-mask.sh runs only in test-mask-e2e" if (j["steps"] || []).any? { |s| s["run"].to_s.include?("check-mask.sh") }
  end
  j = y.dig("jobs", "test-mask-e2e")
  if j.nil?
    bad << "test-mask-e2e: job missing"
  else
    bad << "test-mask-e2e: must use the runs-on of test-core" unless j["runs-on"] && j["runs-on"] == y.dig("jobs", "test-core", "runs-on")
    bad << "test-mask-e2e: must need exactly changes and test-mask-render" unless j["needs"] == %w[changes test-mask-render]
    bad << "test-mask-e2e: job-level if: must be the docs-only gate of test-core" unless j["if"] == gate
    bad << "test-mask-e2e: job-level continue-on-error" if j.key?("continue-on-error") && j["continue-on-error"] != false
    bad << "test-mask-e2e: must not be a matrix" if j.key?("strategy")
    t = j["timeout-minutes"]
    bad << "test-mask-e2e: needs timeout-minutes, a whole number from 1 to 60" unless t.is_a?(Integer) && t >= 1 && t <= 60
    st = j["steps"] || []
    bi = st.index { |s| s["run"].to_s.strip == "make build" }
    di = st.index { |s| s["uses"].to_s.start_with?("actions/download-artifact@") && s["with"] == { "name" => "mask-page", "path" => "${{ runner.temp }}/mask-page" } }
    # Exactly the script, as the floors rule above asks: extra shell around it could hide a failure.
    # With an image path, check-mask.sh never starts Chrome.
    cmd = "scripts/vision-lock.sh scripts/check-mask.sh ./cheapshot \"$RUNNER_TEMP/mask-page/page.png\""
    mi = st.index { |s| s["run"].to_s.strip == cmd }
    bad << "test-mask-e2e: needs a make build step and a download of mask-page, then a step that runs exactly #{cmd}" unless bi && di && mi && [bi, di].max < mi
    vl = "${{ runner.environment == \x27self-hosted\x27 && \x27/Users/Shared/cheapshot-vision.lock\x27 || \x27\x27 }}"
    bad << "test-mask-e2e: the mask step needs env CHEAPSHOT_VISION_LOCK: #{vl} (CHE-730)" unless mi && st[mi].dig("env", "CHEAPSHOT_VISION_LOCK") == vl
    st.select { |s| s["run"].to_s.include?("brew install") }.each do |s|
      bad << "test-mask-e2e: brew install may run only on a hosted runner" unless s["if"] == "${{ runner.environment == \x27github-hosted\x27 }}"
    end
    [bi, di, mi].compact.each do |i|
      bad << "test-mask-e2e: the build, download and mask steps must gate (no continue-on-error, no if:)" if st[i].key?("if") || (st[i].key?("continue-on-error") && st[i]["continue-on-error"] != false)
    end
  end
  r = y.dig("jobs", "test-mask-render")
  if r.nil?
    bad << "test-mask-render: job missing"
  else
    bad << "test-mask-render: must run on ubuntu-latest" unless r["runs-on"] == "ubuntu-latest"
    bad << "test-mask-render: must need the changes job" unless r["needs"] == "changes"
    bad << "test-mask-render: job-level if: must be the docs-only gate of test-core" unless r["if"] == gate
    st = r["steps"] || []
    ri = st.index { |s| s["run"].to_s.strip == "scripts/render-mask-page.sh page.png" }
    ui = st.index { |s| s["uses"].to_s.start_with?("actions/upload-artifact@") && s.dig("with", "name") == "mask-page" && s.dig("with", "path") == "page.png" }
    bad << "test-mask-render: needs a step that runs exactly scripts/render-mask-page.sh page.png, then an upload of page.png as mask-page" unless ri && ui && ri < ui
    bad << "test-mask-render: must gate (no continue-on-error, no step if:)" if r.key?("continue-on-error") || st.any? { |s| s.key?("if") || s.key?("continue-on-error") }
  end
  abort("ci.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml
# CHE-226: `test` is the one check for every macOS test job. It needs changes, test-core,
# test-portable, test-mask-render, test-mask-e2e and each test-slow job, runs on always() so a
# failed or cancelled job makes it fail rather than skip (a
# skipped job reports Success), and passes only through scripts/ci-test-gate.sh, which counts a
# skip only where `changes` printed code=false: a docs-only pull request, or a push to main whose
# tree a green pull request run already tested.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  j = y.dig("jobs", "test")
  if j.nil?
    bad << "test: job missing"
  else
    want = ["changes", "test-core", "test-portable", "test-mask-render", "test-mask-e2e"] + (y["jobs"] || {}).keys.select { |k| k.start_with?("test-slow") }
    needs = j["needs"].is_a?(Array) ? j["needs"] : [j["needs"]].compact
    bad << "test: needs must be exactly #{want.sort.join(", ")}" unless needs.sort == want.sort
    bad << "test: job-level if: must be ${{ always() }}" unless j["if"] == "${{ always() }}"
    bad << "test: job-level continue-on-error" if j.key?("continue-on-error") && j["continue-on-error"] != false
    bad << "test: must not be a matrix" if j.key?("strategy")
    bad << "test: must run on ubuntu-latest (jq, no Mac runner)" unless j["runs-on"] == "ubuntu-latest"
    t = j["timeout-minutes"]
    bad << "test: needs timeout-minutes, a whole number from 1 to 15" unless t.is_a?(Integer) && t >= 1 && t <= 15
    st = (j["steps"] || []).select { |s| s.key?("run") }
    g = st.size == 1 && st[0]
    if g && g["run"].to_s.strip == "scripts/ci-test-gate.sh"
      bad << "test: the gate step needs env NEEDS: ${{ toJSON(needs) }}" unless g.dig("env", "NEEDS") == "${{ toJSON(needs) }}"
      bad << "test: the gate step must gate (no continue-on-error, no if:)" if g.key?("if") || (g.key?("continue-on-error") && g["continue-on-error"] != false)
    else
      bad << "test: needs exactly one run step, and it must run exactly scripts/ci-test-gate.sh"
    end
  end
  abort("ci.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml
# Off-mini plan, move 4: linux-portable builds and tests CheapshotPortable on Linux on every PR.
# It must keep the docs-only gate, run in the swift image pinned by digest, pin its actions to a
# commit SHA like windows-core, run swift test under shell: bash (a container step defaults to
# sh -e, with no pipefail, so tee would hide a failing swift test), then both floor scripts with
# --parallel-log on that step's log, so the redaction suites run once there, not twice.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  gate = "${{ !cancelled() && (needs.changes.result != \x27success\x27 || needs.changes.outputs.code != \x27false\x27) }}"
  j = y.dig("jobs", "linux-portable")
  if j.nil?
    bad << "linux-portable: job missing"
  else
    bad << "linux-portable: must run on ubuntu-latest" unless j["runs-on"] == "ubuntu-latest"
    bad << "linux-portable: must need the changes job" unless j["needs"] == "changes"
    bad << "linux-portable: needs exactly if: #{gate}" unless j["if"] == gate
    bad << "linux-portable: job-level continue-on-error" if j.key?("continue-on-error") && j["continue-on-error"] != false
    c = j["container"]; c = c["image"] if c.is_a?(Hash)
    bad << "linux-portable: container must be a swift image pinned by @sha256 digest" unless c.is_a?(String) && c =~ /\Aswift:[0-9][^@\s]*@sha256:[0-9a-f]{64}\z/
    t = j["timeout-minutes"]
    bad << "linux-portable: needs timeout-minutes, a whole number from 1 to 60" unless t.is_a?(Integer) && t >= 1 && t <= 60
    st = j["steps"] || []
    raw = File.readlines(ARGV[0]).map(&:rstrip)
    st.map { |s| s["uses"] }.compact.each do |u|
      ok = u =~ /\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.\/-]+@[0-9a-f]{40}\z/ && raw.any? { |l| l =~ /uses"?\s*:\s*"?#{Regexp.escape(u)}"?\s+# v[0-9]+\.[0-9]+\.[0-9]+\s*\z/ }
      bad << "linux-portable: pin #{u} to a 40-character SHA with a # vX.Y.Z comment" unless ok
    end
    bad << "linux-portable: no step may have an if: or continue-on-error" if st.any? { |s| s.key?("if") || s.key?("continue-on-error") }
    runs = st.map { |s| s["run"].to_s.strip }
    bi = runs.index("swift build --build-tests")
    ti = runs.index("swift test --skip-build --parallel --num-workers 4 --verbose --skip CookieChainDifferentialTests 2>&1 | tee \"$RUNNER_TEMP/swift-test.log\"")
    fi = runs.index("scripts/check-redact-portable-tests.sh --parallel-log \"$RUNNER_TEMP/swift-test.log\"")
    ri = runs.index("scripts/check-redaction-tests.sh --parallel-log \"$RUNNER_TEMP/swift-test.log\"")
    bad << "linux-portable: needs swift build --build-tests, then a swift test step teeing to $RUNNER_TEMP/swift-test.log, then the redact-portable floors with --parallel-log on it, then scripts/check-redaction-tests.sh --parallel-log on it" unless bi && ti && fi && ri && bi < ti && ti < fi && fi < ri
    bad << "linux-portable: the swift test step needs shell: bash (pipefail through tee)" unless ti && st[ti]["shell"] == "bash"
  end
  abort("ci.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/ci.yml
# CHE-333: windows-core names its ledger test classes one by one in a swift test --filter, so a new
# Ledger*Tests class in CheapshotPortableTests ran on macOS only until someone added it by hand
# (LedgerMigrationAtomicTests, CHE-246). Every such class must be in that filter, or have a floor
# file in scripts/test-floors/redaction/ that windows-core's check-redaction-tests.sh step runs (CHE-48).
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  # Ruby: collect the class names from the test sources, then the names in the Windows filter.
  # The class regex allows attributes (@MainActor, @available(...)) and access, final or
  # nonisolated modifiers before "class" on the same line, so
  # "@MainActor public final class LedgerFooTests:" counts too.
  classes = Dir.glob("Tests/CheapshotPortableTests/**/*.swift").flat_map { |f|
    File.read(f, encoding: "UTF-8").scrub.scan(/^\s*(?:@\w+(?:\([^)\n]*\))?\s+)*(?:(?:public|internal|package|fileprivate|private|open|final|nonisolated)\s+)*class\s+(Ledger[A-Za-z0-9_]*Tests)\s*:/).flatten
  }.uniq
  abort("check-workflows: found no Ledger*Tests classes in Tests/CheapshotPortableTests") if classes.empty?
  # Shell comment lines in a run block do not count as coverage, so a commented-out filter fails.
  # A step with any if: does not count: always-false forms (if: false, ${{ false && true }},
  # ${{ 0 }}) are too many to recognise, so the filter step must have no if: at all (CHE-333
  # second review). It fails closed: a step with an if: leaves its classes missing below.
  steps = (y.dig("jobs", "windows-core", "steps") || []).reject { |s| s.key?("if") }
  runs = steps.map { |s| s["run"].to_s.gsub(/^\s*#.*$/, "") }
  pat = /swift test --filter "CheapshotPortableTests\.\(([A-Za-z0-9_|]+)\)"/
  listed = runs.flat_map { |r| r.scan(pat).flatten.flat_map { |a| a.split("|") } }
  # CHE-48: a gating step that runs scripts/check-redaction-tests.sh runs every suite with a floor
  # file in scripts/test-floors/redaction/, so those classes count as covered too.
  listed += Dir.children("scripts/test-floors/redaction") if runs.any? { |r| r =~ /^\s*scripts\/check-redaction-tests\.sh\s*$/ }
  missing = classes - listed
  abort("windows-weekly.yml: windows-core: add to the portable tests filter, in a step with no if: " + missing.sort.join(", ")) unless missing.empty?
  # swift test --skip takes a regular expression, so a literal name check misses skips such as
  # --skip Ledger. Any --skip in a step that holds the filter fails instead (CHE-333 second review).
  abort("windows-weekly.yml: windows-core: the step with the portable tests filter must not use --skip") if runs.any? { |r| r.match?(pat) && r.match?(/--skip\b/) }
' .github/workflows/windows-weekly.yml
# CHE-251: on Windows the Cookie differential fuzz (about 21 minutes there since CHE-180) runs in
# its own windows-cookie-fuzz job beside windows-core, which held it in its floors step and ran
# out its 30 minutes. scripts/check-redact-portable-tests.sh drops the suite from its default
# filter and floors only under Git Bash on Windows, so macOS still runs it with its floor (3 or more);
# the new job must run it with that floor, gate like windows-core, and have a time limit.
ruby -ryaml -e '
  y = begin; YAML.load_file(ARGV[0], aliases: true); rescue ArgumentError; YAML.load_file(ARGV[0]); end
  bad = []
  j = y.dig("jobs", "windows-cookie-fuzz")
  if j.nil?
    bad << "windows-cookie-fuzz: job missing"
  else
    bad << "windows-cookie-fuzz: must run on windows-latest" unless j["runs-on"] == "windows-latest"
    bad << "windows-cookie-fuzz: job-level if: (the job could be skipped)" if j.key?("if")
    bad << "windows-cookie-fuzz: job-level continue-on-error" if j.key?("continue-on-error") && j["continue-on-error"] != false
    bad << "windows-cookie-fuzz: must not be a matrix" if j.key?("strategy")
    t = j["timeout-minutes"]
    bad << "windows-cookie-fuzz: needs timeout-minutes, a whole number from 1 to 60" unless t.is_a?(Integer) && t >= 1 && t <= 60
    st = j["steps"] || []
    bad << "windows-cookie-fuzz: must keep LF line endings (core.autocrlf false)" unless st.any? { |s| s["run"].to_s.strip == "git config --global core.autocrlf false" }
    bad << "windows-cookie-fuzz: must not run swift test directly (use scripts/run-slow-suite.sh)" if st.any? { |s| s["run"].to_s.include?("swift test") }
    runs = st.select { |s| s["run"].to_s.include?("run-slow-suite.sh") }
    m = runs.size == 1 && runs[0]["run"].to_s.strip.match(/\Ascripts\/run-slow-suite\.sh CookieChainDifferentialTests ([0-9]+) CheapshotPortableTests\z/)
    bad << "windows-cookie-fuzz: needs exactly one step that runs exactly scripts/run-slow-suite.sh CookieChainDifferentialTests <floor from 3> CheapshotPortableTests" unless m && m[1].to_i >= 3
    # CHE-330: the same floor as the macOS one, so a raise there cannot leave Windows behind.
    ff = "scripts/test-floors/redact-portable/CookieChainDifferentialTests"
    fl = File.file?(ff) ? File.read(ff).gsub(/#.*/, "").strip : ""
    bad << "windows-cookie-fuzz: floor #{m[1]} must match #{ff} (#{fl})" if m && m[1] != fl
    runs.each do |s|
      bad << "windows-cookie-fuzz: the run-slow-suite.sh step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false)
      bad << "windows-cookie-fuzz: the run-slow-suite.sh step needs shell: bash" unless s["shell"] == "bash"
    end
  end
  # CHE-330: windows-core gets the same runner and time-limit asserts as windows-cookie-fuzz.
  w = y.dig("jobs", "windows-core")
  if w.nil?
    bad << "windows-core: job missing"
  else
    bad << "windows-core: must run on windows-latest" unless w["runs-on"] == "windows-latest"
    wt = w["timeout-minutes"]
    bad << "windows-core: needs timeout-minutes, a whole number from 1 to 60" unless wt.is_a?(Integer) && wt >= 1 && wt <= 60
  end
  abort("windows-weekly.yml: " + bad.join("; ")) unless bad.empty?
' .github/workflows/windows-weekly.yml
# Run the floors script under a stub uname and a stub swift that prints its arguments: on Darwin
# (macOS test-portable) the suite must stay in the filter and keep a floor of at least 3; under Git Bash
# (MINGW) it must be gone from both, since windows-cookie-fuzz runs it. A grep for the floor's
# text alone would pass if the Windows case were widened to match Darwin.
stub=$(mktemp -d "${TMPDIR:-/tmp}/check-workflows-stub.XXXXXX")
printf '#!/bin/sh\necho "$STUB_UNAME"\n' >"$stub/uname"
# The stub swift also leaves a marker, so a run whose output is thrown away is still seen.
printf '#!/bin/sh\necho "STUB_SWIFT $*"\n: >"%s/swift-ran"\n' "$stub" >"$stub/swift"
chmod +x "$stub/uname" "$stub/swift"
p=scripts/check-redact-portable-tests.sh
mac=$(STUB_UNAME=Darwin PATH="$stub:$PATH" sh $p 2>&1 || true)
win=$(STUB_UNAME=MINGW64_NT-10.0 PATH="$stub:$PATH" sh $p 2>&1 || true)
# macOS test-portable runs it with --log on the Portable tests step's output: the Cookie floor must still apply
# there, and no second swift test may start. The log ran no suite, so every floor reads 0.
printf "Test Suite 'Selected tests' started at 2026-12-05 00:00:00.000.\n" >"$stub/tests.log"
rm -f "$stub/swift-ran"
maclog=$(STUB_UNAME=Darwin PATH="$stub:$PATH" sh $p --log "$stub/tests.log" 2>&1 || true)
if [ -e "$stub/swift-ran" ]; then logswift=yes; else logswift=no; fi
rm -rf "${stub:?}"
echo "$maclog" | grep -Eq 'CookieChainDifferentialTests: ran 0, floor ([3-9]|[1-9][0-9]+)$' || { echo "$p --log: on macOS CookieChainDifferentialTests must keep a floor of at least 3"; exit 1; }
echo "$maclog" | grep -q '^FAIL: ' || { echo "$p --log: a log with no suites in it must fail"; exit 1; }
if [ "$logswift" = yes ] || echo "$maclog" | grep -q 'STUB_SWIFT'; then echo "$p --log: must read the log, not run swift test again"; exit 1; fi
echo "$mac" | grep -q 'STUB_SWIFT test --filter .*CookieChainDifferential' || { echo "$p: on macOS the default filter must keep CookieChainDifferential"; exit 1; }
echo "$mac" | grep -Eq 'CookieChainDifferentialTests: ran 0, floor ([3-9]|[1-9][0-9]+)$' || { echo "$p: on macOS CookieChainDifferentialTests must keep a floor of at least 3"; exit 1; }
echo "$win" | grep -q 'STUB_SWIFT test --filter' || { echo "$p: the Windows stub run never reached swift test"; exit 1; }
if echo "$win" | grep -q 'CookieChainDifferential'; then echo "$p: on Windows CookieChainDifferential must be left to windows-cookie-fuzz"; exit 1; fi
# CHE-182: ios-core never runs on pull requests; since CHE-496 it runs daily and by hand only, not on
# push to main (each push run held a hosted Mac runner the PR queue needed). Its one test run
# outgrew the timeout, so it is split like ci.yml's test-slow jobs: ios-core skips the slow suites,
# and each ios-slow-* job runs one of them against its floor file, the same suites as ci.yml's test-slow
# jobs, so none drops out of the iOS run or runs twice.
i=.github/workflows/ios-core.yml
test -f $i || { echo "$i missing"; exit 1; }
ruby -ryaml -e '
  y = YAML.load_file(ARGV[0])
  ci = YAML.load_file(ARGV[1])
  on = y["on"] || y[true]
  bad = []
  # CHE-496: an allowlist, not a list of refused triggers, so push, pull_request, merge_group,
  # workflow_run and the rest cannot bring back a macOS run per PR or merge.
  got = on.is_a?(Hash) ? on.keys.map(&:to_s).sort.join(", ") : on.inspect
  on = {} unless on.is_a?(Hash)
  bad << "triggers must be exactly schedule and workflow_dispatch, never push or pull_request (CHE-496: daily and by hand only; got #{got})" unless on.keys.map(&:to_s).sort == ["schedule", "workflow_dispatch"]
  bad << "needs a schedule" unless on["schedule"].is_a?(Array) && !on["schedule"].empty?
  jobs = y["jobs"] || {}
  jobs.each do |name, j|
    t = j["timeout-minutes"]
    bad << "#{name}: needs timeout-minutes, a whole number from 1 to 60" unless t.is_a?(Integer) && t >= 1 && t <= 60
  end
  core = jobs["ios-core"] || {}
  bad << "ios-core: job must gate (no if:, no continue-on-error)" if core.key?("if") || (core.key?("continue-on-error") && core["continue-on-error"] != false)
  steps = (y.dig("jobs", "ios-core", "steps") || []).map { |s| s["run"].to_s.strip }
  bad << "must run the check-ios-core self-test" unless steps.include?("sh scripts/test-check-ios-core.sh")
  main = steps.select { |r| r.start_with?("scripts/check-ios-core.sh") }
  (core["steps"] || []).select { |s| s["run"].to_s.strip.start_with?("scripts/check-ios-core.sh") }.each do |s|
    bad << "ios-core: the check-ios-core.sh step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false)
  end
  m = main.size == 1 && main[0].match(/\Ascripts\/check-ios-core\.sh((?: --skip [A-Za-z0-9_]+)*)\z/)
  skips = m ? m[1].scan(/--skip ([A-Za-z0-9_]+)/).flatten : nil
  bad << "ios-core: needs exactly one step that runs scripts/check-ios-core.sh [--skip <Suite>]..." unless skips
  # CHE-919: ios-core runs only CheapshotCoreTests, so CheapshotPortableTests (the golden cases)
  # must run in ios-portable, a gating job with one step that runs exactly --portable.
  port = jobs["ios-portable"]
  if port.is_a?(Hash)
    bad << "ios-portable: job must gate (no if:, no continue-on-error)" if port.key?("if") || (port.key?("continue-on-error") && port["continue-on-error"] != false)
    # ios-core is red on most days, so a needs: would skip the golden cases with it.
    bad << "ios-portable: job must not set needs:" if port.key?("needs")
    pst = (port["steps"] || []).select { |s| s["run"].to_s.include?("check-ios-core.sh") }
    bad << "ios-portable: needs exactly one step that runs exactly scripts/check-ios-core.sh --portable" unless pst.size == 1 && pst[0]["run"].to_s.strip == "scripts/check-ios-core.sh --portable"
    pst.each { |s| bad << "ios-portable: the check-ios-core.sh step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false) }
  else
    bad << "ios-portable: job missing; CheapshotPortableTests and the golden cases run only there (CHE-919)"
  end
  suites = []
  jobs.keys.select { |k| k.start_with?("ios-slow") }.each do |name|
    st = (jobs[name]["steps"] || []).select { |s| s["run"].to_s.include?("check-ios-core.sh") }
    # CHE-389: no floor in the step, so the job reads scripts/test-floors/slow/<Suite>, the file the
    # macOS test-slow job reads: one floor per suite, which cannot drift apart (was a parity check).
    sm = st.size == 1 && st[0]["run"].to_s.strip.match(/\Ascripts\/check-ios-core\.sh --suite ([A-Za-z0-9_]+)\z/)
    if sm then suites << sm[1] else bad << "#{name}: needs exactly one step that runs exactly scripts/check-ios-core.sh --suite <Suite>, with its floor in scripts/test-floors/slow/<Suite>" end
    st.each { |s| bad << "#{name}: the check-ios-core.sh step must gate (no continue-on-error, no if:)" if s.key?("if") || (s.key?("continue-on-error") && s["continue-on-error"] != false) }
    # PR #113 review: a job-level if: would drop the suite from iOS while ios-core still skips it.
    bad << "#{name}: job must not set if:" if jobs[name].key?("if")
    bad << "#{name}: job must not set continue-on-error" if jobs[name].key?("continue-on-error") && jobs[name]["continue-on-error"] != false
  end
  bad << "ios-slow-*: each suite once" unless suites.uniq.size == suites.size
  bad << "ios-core: --skip list (#{(skips || []).sort.join(", ")}) must match the ios-slow-* suites (#{suites.sort.join(", ")})" unless skips && skips.sort == suites.sort
  slow = []
  (ci["jobs"] || {}).each do |k, j|
    next unless k.start_with?("test-slow")
    (j["steps"] || []).each { |s| (mm = s["run"].to_s.strip.match(/\Ascripts\/run-slow-suite\.sh ([A-Za-z0-9_]+)/)) && slow << mm[1] }
  end
  bad << "ios-slow-* suites (#{suites.sort.join(", ")}) must match ci.yml test-slow suites (#{slow.sort.join(", ")})" unless suites.sort == slow.sort
  abort("ios-core.yml: " + bad.join("; ")) unless bad.empty?
' $i .github/workflows/ci.yml
# windows-core and windows-cookie-fuzz run weekly and by hand only, from windows-weekly.yml (Ryan,
# 2026-12-12: "What about running it weekly"), not on every pull request or push to main. An
# allowlist of triggers, as for ios-core.yml, and neither job may come back to ci.yml.
v=.github/workflows/windows-weekly.yml
test -f $v || { echo "$v missing"; exit 1; }
ruby -ryaml -e '
  y = YAML.load_file(ARGV[0])
  ci = YAML.load_file(ARGV[1])
  on = y["on"] || y[true]
  bad = []
  got = on.is_a?(Hash) ? on.keys.map(&:to_s).sort.join(", ") : on.inspect
  on = {} unless on.is_a?(Hash)
  bad << "triggers must be exactly schedule and workflow_dispatch, never push or pull_request (weekly and by hand only; got #{got})" unless on.keys.map(&:to_s).sort == ["schedule", "workflow_dispatch"]
  bad << "needs a schedule" unless on["schedule"].is_a?(Array) && !on["schedule"].empty?
  %w[windows-core windows-cookie-fuzz].each do |job|
    bad << "#{job}: job missing" unless y.dig("jobs", job)
    bad << "#{job}: runs from windows-weekly.yml now, not ci.yml" if ci.dig("jobs", job)
  end
  abort("windows-weekly.yml: " + bad.join("; ")) unless bad.empty?
' $v .github/workflows/ci.yml
# CHE-48: the ledger suites gate windows-core through check-redaction-tests.sh (each has a floor
# file in scripts/test-floors/redaction/), and the not-gating step no longer names them.
for s in LedgerTests LedgerMigrationTests LedgerEdgeCaseTests LedgerEntryCodingTests LedgerMigrationOrderTests LedgerMigrationAtomicTests; do
  [ -f "scripts/test-floors/redaction/$s" ] || { echo "FAIL: scripts/test-floors/redaction/$s missing: the ledger suites must gate windows-core (CHE-48)"; exit 1; }
done
ruby -ryaml -e '
  # Parsed, not line-scanned (Neon review): block scalars, unnamed steps and comments all count right.
  steps = (YAML.load_file(ARGV[0]).dig("jobs", "windows-core", "steps") or abort("windows-weekly.yml: windows-core: job or steps missing"))
  # Only check-redaction-tests.sh may run them: a run: step naming a Ledger suite is the old
  # not-gating step (continue-on-error) coming back.
  bad = steps.select { |st| st["run"].to_s =~ /Ledger/ }.map { |st| st["name"] || st["run"].to_s.lines.first.to_s.strip }
  abort("windows-weekly.yml: windows-core: a step runs ledger tests outside check-redaction-tests.sh (CHE-48): " + bad.join("; ")) unless bad.empty?
' .github/workflows/windows-weekly.yml || exit 1

# CHE-46: windows-core actions pinned to SHAs with a # vX.Y.Z comment.
sh scripts/check-windows-pins.sh
sh scripts/test-check-windows-pins.sh
sh scripts/test-t3-install-helper.sh
sh scripts/test-ci-changes.sh
sh scripts/test-ci-test-gate.sh
sh scripts/test-ci-same-tree.sh
sh scripts/test-check-test-floors.sh
sh scripts/test-check-vision-disk.sh
sh scripts/test-run-slow-suite.sh
sh scripts/test-lib-parallel.sh
# Arm tests for the check and helper scripts (CHE-886 to CHE-892).
sh scripts/test-render-formula.sh
sh scripts/test-check-readme.sh
sh scripts/test-check-codex-doc.sh
sh scripts/test-sign-local-usage.sh
sh scripts/test-check-no-canimport-appkit.sh
sh scripts/test-check-formula.sh
sh scripts/test-agy-schema-drift.sh
echo "ok: workflows parse and carry the required steps"
