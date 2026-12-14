#!/bin/sh
# Tests for scripts/check-no-canimport-appkit.sh (CHE-890), the guard that keeps an AppKit
# canImport out of Sources, Tests and Package.swift (CS-12, PR #51). Each case builds a
# throwaway tree with the guard copied to scripts/ and checks the guard's exit code and message,
# so the real checkout is never scanned and nothing here writes to it.
# Cases: a clean tree passes; a match in Sources, in Tests and in Package.swift each fails and
# names the file; the same text in a non-swift file is ignored; and a grep error fails closed.
# scripts/test-check-ios-core.sh covers the guard's use inside check-ios-core.sh; this covers the
# script on its own.
set -e
# CDPATH could make `cd` print a path or land in another tree; clear it before the first cd.
unset CDPATH
cd "$(dirname "$0")/.."
root="$(pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/canimport.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
# The forbidden text, built from two quotes joined by the shell, so this file never holds it
# whole and a scan of the checkout for it does not trip on the test.
appkit='canImport(''AppKit)'
pass=0; fail=0

# tree <name>: a fresh tree with the guard at scripts/, a clean Sources, Tests and Package.swift.
tree() {
  t="$work/$1"
  rm -rf "$t"
  mkdir -p "$t/scripts" "$t/Sources/Core" "$t/Tests/CoreTests"
  cp "$root/scripts/check-no-canimport-appkit.sh" "$t/scripts/check-no-canimport-appkit.sh"
  printf 'let answer = 42\n' > "$t/Sources/Core/Clean.swift"
  printf 'let sample = 1\n' > "$t/Tests/CoreTests/CleanTests.swift"
  printf '// swift-tools-version:6.0\n' > "$t/Package.swift"
}

# case_ <name> <want exit: 0 or 1> <tree> <text the output must carry, empty means no output>
# The guard runs with $guard_path as PATH (the stub grep dir is prepended only for the last case);
# the harness's own grep below always uses the real PATH.
guard_path=$PATH
case_() {
  name=$1; want=$2; dir=$3; wanttext=$4
  code=0
  out="$(PATH="$guard_path" sh "$dir/scripts/check-no-canimport-appkit.sh" 2>&1)" || code=$?
  okout=0
  if [ -z "$wanttext" ]; then
    [ -z "$out" ] || okout=1
  else
    printf '%s\n' "$out" | grep -qF -- "$wanttext" || okout=1
  fi
  if [ "$code" -eq "$want" ] && [ "$okout" -eq 0 ]; then
    pass=$((pass+1)); echo "ok    $name (exit $code)"
  else
    fail=$((fail+1)); echo "FAIL  $name (exit $code, wanted $want, looked for: ${wanttext:-no output})"
    printf '%s\n' "$out" | sed 's/^/      /'
  fi
}

# A clean tree passes and the guard says nothing.
tree clean
case_ "clean tree passes" 0 "$work/clean" ""

# A match in a Sources .swift file fails and names the file.
tree sources
printf '#if %s\nimport AppKit\n#endif\n' "$appkit" > "$work/sources/Sources/Core/Bad.swift"
case_ "a match in Sources fails and names the file" 1 "$work/sources" "Sources/Core/Bad.swift"

# A match in a Tests .swift file fails and names the file.
tree tests
printf '#if %s\nimport AppKit\n#endif\n' "$appkit" > "$work/tests/Tests/CoreTests/BadTests.swift"
case_ "a match in Tests fails and names the file" 1 "$work/tests" "Tests/CoreTests/BadTests.swift"

# A match in Package.swift fails and names the file.
tree manifest
printf '// swift-tools-version:6.0\n#if %s\n#endif\n' "$appkit" > "$work/manifest/Package.swift"
case_ "a match in Package.swift fails and names the file" 1 "$work/manifest" "Package.swift:"

# The same text in a non-swift file is ignored: grep is told to take only *.swift.
tree markdown
printf 'This note mentions %s but is not Swift.\n' "$appkit" > "$work/markdown/Sources/notes.md"
case_ "the same text in a .md is ignored" 0 "$work/markdown" ""

# The fail-closed arm. GNU grep exits 2 when an operand is missing, but BSD grep 2.6 with
# --include skips a missing folder silently, so a missing Sources folder cannot be relied on to
# make the real grep error here. A fake grep that reports the missing operand and exits 2, as GNU
# grep does, stands in: the guard must stop on any code but 1, and say why.
mkdir -p "$work/bin"
real_grep=$(command -v grep)
cat > "$work/bin/grep" <<FAKEGREP
#!/bin/sh
case "\$*" in
  *AppKit*)
    for arg in "\$@"; do
      case "\$arg" in
        -*|*AppKit*) ;;
        *) [ -e "\$arg" ] || { printf 'grep: %s: No such file or directory\n' "\$arg" >&2; exit 2; } ;;
      esac
    done ;;
esac
exec "$real_grep" "\$@"
FAKEGREP
chmod +x "$work/bin/grep"
tree nosources
rm -rf "$work/nosources/Sources"
guard_path="$work/bin:$PATH"
case_ "a missing Sources folder fails closed" 1 "$work/nosources" "grep exit 2"

echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
