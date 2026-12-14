#!/bin/sh
# Tests for scripts/agy-schema-drift.sh exit codes (CHE-892), offline. Builds a temp tree holding
# a copy of the script, a SOURCE.md in the line formats its sed patterns read, and a hooks doc,
# then puts a stub agy on PATH so the real agy is never called and no real repo file is touched.
# Model: scripts/test-check-vision-disk.sh.
set -e
# CDPATH could make `cd` print a path or land in another tree; clear it before the first cd.
unset CDPATH
cd "$(dirname "$0")/.."
unset AGY_HOOKS_DOC AGY_FINDINGS

d=$(mktemp -d)
# Remove the temp dir on every exit, not only the last line: set -e or a signal would leak it.
trap 'rm -rf "${d:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
fail=0

# The script calls jq, shasum and the usual text tools. Build a PATH holding only those, so a real
# agy elsewhere on PATH cannot be found in case A, and the stub in the other cases is the only agy.
mkdir -p "$d/minbin"
for t in sh dirname sed shasum cut head jq; do
  p=$(command -v "$t") || { echo "FAIL: $t is not installed"; exit 1; }
  ln -s "$p" "$d/minbin/$t"
done

# Stub agy: answers --version and exactly `plugin validate --strict --json ./agy-plugin`; any
# other plugin call exits 64. AGY_FINDINGS=status prints a clean list but exits 1. AGY_FINDINGS=bad makes the
# findings list non-empty, the failed validate case. Nothing here is secret-shaped.
mkdir -p "$d/stub"
cat >"$d/stub/agy" <<'EOF2'
#!/bin/sh
[ -n "${AGY_CALLS:-}" ] && printf '%s\n' "$*" >> "$AGY_CALLS"
case $1 in
  --version) echo "agy 1.5.30 (stub)"; exit 0 ;;
  plugin)
    # Pin the exact call: a dropped --strict or a wrong folder must fail the test, not pass.
    [ "$*" = "plugin validate --strict --json ./agy-plugin" ] || { echo "stub: unexpected args: $*" >&2; exit 64; }
    if [ "${AGY_FINDINGS:-}" = bad ]; then
      printf '{"findings":[{"rule":"stub"}]}\n'
    elif [ "${AGY_FINDINGS:-}" = status ]; then
      # A clean findings list with a failed exit: the script must still report FAIL.
      printf '{"findings":[]}\n'; exit 1
    else
      printf '{"findings":[]}\n'
    fi
    exit 0 ;;
esac
exit 0
EOF2
chmod +x "$d/stub/agy"

# Temp repo: the copied script, the hooks doc it hashes, and SOURCE.md.
mkdir -p "$d/repo/scripts" "$d/repo/agy-plugin/tests"
cp scripts/agy-schema-drift.sh "$d/repo/scripts/"
doc="$d/repo/hooks.md"
printf '# hooks (stub)\n\nNot the real agy doc.\n' >"$doc"
good=$(shasum -a 256 "$doc" | cut -d' ' -f1)

# mksource <sha>: SOURCE.md with a recorded agy version line and a sha256 line, the formats the
# script's sed patterns read. Backticks are escaped so the heredoc leaves them literal.
mksource() {
  cat >"$d/repo/agy-plugin/tests/SOURCE.md" <<EOF2
# Stub source

- agy version: 1.5.30 (\`agy --version\`)
- sha256 of \`hooks.md\`: \`$1\`
EOF2
}

# check <PATH> <want exit status> <label> <substring in output, or -> <command...>
check() {
  p=$1; want=$2; label=$3; needle=$4; shift 4
  got=0
  out=$(PATH="$p" "$@" 2>&1) || got=$?
  [ "$got" -eq "$want" ] || { echo "FAIL: $label: want exit $want, got $got: $out"; fail=1; }
  if [ "$needle" != "-" ]; then
    case $out in
      *"$needle"*) : ;;
      *) echo "FAIL: $label: no '$needle' in output: $out"; fail=1 ;;
    esac
  fi
}

# A. No agy on PATH exits 2. Only minbin is on PATH, so a real agy cannot be found.
mksource "$good"
AGY_HOOKS_DOC="$doc"; export AGY_HOOKS_DOC
check "$d/minbin" 2 "no agy exits 2" "agy is not on PATH" sh "$d/repo/scripts/agy-schema-drift.sh"

# B. A missing hooks doc exits 2, before the stub agy is ever asked anything.
AGY_HOOKS_DOC="$d/no-such-hooks.md"; export AGY_HOOKS_DOC
mksource "$good"
AGY_CALLS="$d/agy.calls"; export AGY_CALLS
: > "$AGY_CALLS"
check "$d/stub:$d/minbin" 2 "missing doc exits 2" "agy hooks doc not found" sh "$d/repo/scripts/agy-schema-drift.sh"
[ ! -s "$AGY_CALLS" ] || { echo "FAIL: missing doc exits 2: agy was called: $(cat "$AGY_CALLS")"; fail=1; }
unset AGY_CALLS

# C. A recorded sha matching the doc and a clean validate exits 0 and says both are ok.
AGY_HOOKS_DOC="$doc"; export AGY_HOOKS_DOC
mksource "$good"
check "$d/stub:$d/minbin" 0 "matching sha exits 0" "ok: hooks.md unchanged" sh "$d/repo/scripts/agy-schema-drift.sh"
check "$d/stub:$d/minbin" 0 "clean validate exits 0" "ok: agy plugin validate --strict" sh "$d/repo/scripts/agy-schema-drift.sh"

# D. A recorded sha that does not match the doc exits 1 and prints DRIFT.
mksource "$(printf '%064d' 0)"
check "$d/stub:$d/minbin" 1 "changed doc exits 1" "DRIFT" sh "$d/repo/scripts/agy-schema-drift.sh"

# E. A matching sha but a validate that reports findings exits 1 and prints FAIL.
mksource "$good"
AGY_FINDINGS=bad; export AGY_FINDINGS
check "$d/stub:$d/minbin" 1 "findings exit 1" "FAIL: agy plugin validate --strict" sh "$d/repo/scripts/agy-schema-drift.sh"
unset AGY_FINDINGS

# F. A clean findings list but a non-zero agy exit still exits 1 and prints FAIL.
mksource "$good"
AGY_FINDINGS=status; export AGY_FINDINGS
check "$d/stub:$d/minbin" 1 "agy exit status 1 exits 1" "FAIL: agy plugin validate --strict" sh "$d/repo/scripts/agy-schema-drift.sh"
unset AGY_FINDINGS

[ "$fail" -eq 0 ] || exit 1
echo "test-agy-schema-drift.sh: ok"
