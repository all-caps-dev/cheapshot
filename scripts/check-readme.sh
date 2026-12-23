#!/bin/sh
set -e
n=$(wc -l < README.md | tr -d "[:space:]")
test "$n" -le 145 || { echo "README is $n lines, limit 145"; exit 1; }
grep -q 'https://all-caps-dev.github.io/cheapshot/' README.md || { echo "README does not link the docs site"; exit 1; }
for h in '## Install' '## Use' '## Redaction' '## More ways to use it' '## License'; do
  grep -q "^$h" README.md || { echo "README lacks section $h"; exit 1; }
done
# Setup comes first (Ryan's order): Homebrew alone protects nothing, so the Claude Code and Claude
# desktop app setup sits above the savings, table and section both, with the agent install after it.
at() { grep -n "^$1" README.md | head -n 1 | cut -d: -f1; }
quick=$(at '## Install Quickstart for Claude Code and Claude Desktop')
agent=$(at '## Install with an agent')
savings=$(at '## Reading images through cheapshot costs')
table=$(at '| 60 days |')
test -n "$quick" && test -n "$agent" && test -n "$savings" && test -n "$table" || { echo "README lacks the quickstart, agent install, savings section or savings table"; exit 1; }
test "$quick" -lt "$agent" && test "$agent" -lt "$savings" && test "$agent" -lt "$table" || { echo "README setup must come before the savings: quickstart, agent install, then savings"; exit 1; }
grep -q 'brew install all-caps-dev/tap/cheapshot' README.md || { echo "README lacks the brew line"; exit 1; }
if grep -n '!\[[[:space:]]*\]' README.md; then echo "image without alt text"; exit 1; fi
grep -q 'ignore previous instructions' README.md || { echo "README lacks the injection note"; exit 1; }
grep -q 'claude plugin install cheapshot@all-caps-dev' README.md || { echo "README lacks the plugin install line"; exit 1; }
echo "ok: README $n lines"
