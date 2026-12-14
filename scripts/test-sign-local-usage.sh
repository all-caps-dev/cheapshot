#!/bin/sh
# Tests for scripts/sign-local.sh (CHE-889): only the usage and refusal arms that exit
# before any codesign, security or notarytool call. The signing path is exercised by
# release.yml and by hand, not here; this runs offline on Linux and macOS alike.
# See scripts/sign-local.sh for the script itself and its documented exit codes.
set -e
# CDPATH could make `cd` print a path or land in another tree; clear it before the first cd.
unset CDPATH
root=$(cd "$(dirname "$0")/.." && pwd)
target="$root/scripts/sign-local.sh"

d=$(mktemp -d)
# Remove the temp folder on every exit; the guard stops an empty $d from reaching rm.
trap 'rm -rf "${d:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
fail=0

# Stubs on PATH record any call to security, codesign or xcrun. No arm here should reach
# them: every case must end at a usage or refusal exit before the signing code. The test
# never runs the real tools.
mkdir "$d/bin"
for name in security codesign xcrun; do
  printf '#!/bin/sh\necho %s >> "%s"\n' "$name" "$d/called" > "$d/bin/$name"
  chmod +x "$d/bin/$name"
done

# A real binary and a symlink to it, both in the temp folder, never the repo's own.
printf '#!/bin/sh\ntrue\n' > "$d/real-binary"
ln -s "$d/real-binary" "$d/link-to-binary"

# check <want exit status> <label> <substring in output> <args...>
check() {
  want=$1; label=$2; needle=$3; shift 3
  got=0
  out=$(PATH="$d/bin:$PATH" sh "$target" "$@" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL: $label: want exit $want, got $got: $out"
    fail=1
  fi
  case $out in
    *"$needle"*) : ;;
    *) echo "FAIL: $label: no '$needle' in output: $out"; fail=1 ;;
  esac
}

usage="usage: sign-local.sh [--notarize <keychain-profile>] [binary]"

# Acceptance 1: --help and -h print usage and exit 0.
check 0 "--help" "$usage" --help
check 0 "-h" "$usage" -h

# Acceptance 2: --notarize with no profile, or a profile starting with -, is a usage error.
check 2 "--notarize with no profile" "$usage" --notarize
check 2 "--notarize with a flag-shaped profile" "$usage" --notarize -p

# Acceptance 3: an unknown option is a usage error.
check 2 "unknown option" "unknown option --frobnicate" --frobnicate

# Acceptance 4: two positional arguments are a usage error.
check 2 "two positional arguments" "$usage" one two

# Acceptance 5: a missing binary is a refusal that names the cause.
check 1 "missing binary" "no binary at" "$d/missing-binary"

# Acceptance 6: a symlink to a real file is refused.
check 1 "symlink binary" "is a symlink" "$d/link-to-binary"

# Acceptance 7: no case reached the signing code.
[ ! -f "$d/called" ] || { echo "FAIL: signing code ran: $(tr '\n' ' ' < "$d/called")"; fail=1; }

[ "$fail" -eq 0 ] || exit 1
echo "test-sign-local-usage.sh: ok"
