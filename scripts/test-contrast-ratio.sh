#!/bin/sh
# Tests for scripts/contrast-ratio.sh (CHE-767). contrast-ratio.sh gates the site colours from
# scripts/check-site.sh, so this file pins its pair table, its AA and AAA calls, its exit codes
# and its two parse errors. POSIX sh plus awk only: no Swift build and no network.
#
# The script itself prints "<fg> on <bg>: <ratio>:1 AA:<pass|fail> AAA:<pass|fail>" on stdout, and
# usage or a parse error on stderr. It exits 0 on an AA pass, 1 on an AA fail, 2 on a bad call.
set -e

# Repo root first, so every call below uses the same path relative to the root that CI uses.
cd "$(dirname "$0")/.."
script=scripts/contrast-ratio.sh

fail=0
n=0

# exact <want exit> <want whole stdout line> <args...>: run scripts/contrast-ratio.sh and compare
# the whole line, so the format is pinned too, not just the numbers.
exact() {
  want=$1; line=$2; shift 2
  n=$((n + 1))
  set +e
  out=$(sh "$script" "$@" 2>&1)
  got=$?
  set -e
  if [ "$got" != "$want" ]; then
    echo "FAIL (case $n): want exit $want, got $got"; printf '%s\n' "$out" | sed 's/^/  /'
    fail=1; return
  fi
  if [ "$out" != "$line" ]; then
    echo "FAIL (case $n): want '$line', got '$out'"
    fail=1; return
  fi
}

# check <want exit> <want substring> <args...>: same, for the multi-line usage and error blocks.
check() {
  want=$1; line=$2; shift 2
  n=$((n + 1))
  set +e
  out=$(sh "$script" "$@" 2>&1)
  got=$?
  set -e
  if [ "$got" != "$want" ]; then
    echo "FAIL (case $n): want exit $want, got $got"; printf '%s\n' "$out" | sed 's/^/  /'
    fail=1; return
  fi
  if ! printf '%s\n' "$out" | /usr/bin/grep -qF -- "$line"; then
    echo "FAIL (case $n): output lacks '$line'"; printf '%s\n' "$out" | sed 's/^/  /'
    fail=1; return
  fi
}

# same <label> <args...>: the two calls must reduce to one ratio token each (case forms, not text).
same() {
  label=$1; shift
  n=$((n + 1))
  set +e
  a=$(sh "$script" "$1" "$3" 2>&1)
  b=$(sh "$script" "$2" "$3" 2>&1)
  set -e
  ra=$(ratio_of "$a")
  rb=$(ratio_of "$b")
  if [ -z "$ra" ] || [ "$ra" != "$rb" ]; then
    echo "FAIL ($label): $1 gives '$ra', $2 gives '$rb'"
    fail=1; return
  fi
}

# ratio_of <line>: the "<num>:1" token, wherever it sits (an oklch argument carries spaces).
ratio_of() {
  printf '%s\n' "$1" | awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^[0-9.]+:1$/) { print $i; exit } }'
}

# 1. Black on white, the maximum: 21.00:1, both AA and AAA for normal text, exit 0.
exact 0 "#000 on #fff: 21.00:1 AA:pass AAA:pass" "#000" "#fff"

# 2. The same pair in six digits gives the same ratio.
exact 0 "#000000 on #ffffff: 21.00:1 AA:pass AAA:pass" "#000000" "#ffffff"
same "three digit equals six digit" "#000" "#000000" "#fff"

# 3. A grey just under the AA line: 4.48:1 fails AA, so it gates with exit 1.
exact 1 "#777777 on #ffffff: 4.48:1 AA:fail AAA:fail" "#777777" "#ffffff"

# 4. One step lighter passes AA but not AAA: 4.54:1, exit 0.
exact 0 "#767676 on #ffffff: 4.54:1 AA:pass AAA:fail" "#767676" "#ffffff"

# 5. A three-digit grey is the six-digit grey, so it fails AA the same way.
exact 1 "#777 on #ffffff: 4.48:1 AA:fail AAA:fail" "#777" "#ffffff"
same "grey three digit equals six digit" "#777" "#777777" "#ffffff"

# 6. Order does not matter: the lighter colour is the numerator either way.
exact 0 "#fff on #000: 21.00:1 AA:pass AAA:pass" "#fff" "#000"

# 7. One argument is a bad call: the usage line, and exit 2, not a silent pass.
check 2 "usage: contrast-ratio.sh <fg> <bg>" "#000"

# 8. No argument at all: the same usage line and exit 2.
check 2 "usage: contrast-ratio.sh <fg> <bg>"

# 9. A two-digit hex is a parse error, on the foreground: exit 2 with the parse message.
check 2 "cannot parse colour" "#zz" "#fff"

# 10. A five-digit hex is a parse error too, and the background is checked as well as the front.
check 2 "cannot parse colour" "#000" "#12345"

# 11. A form the script does not know: exit 2, still the parse message.
check 2 "cannot parse colour" "rgb(0 0 0)" "#fff"

# 12. oklch, the form the built CSS carries. Full white on black is the maximum again.
exact 0 "oklch(100% 0 0) on #000: 21.00:1 AA:pass AAA:pass" "oklch(100% 0 0)" "#000"

# 13. A mid oklch grey on white: 6.00:1, so AA passes and AAA does not. The hex of the same grey
# rounds one cent higher, which is why each form is pinned on its own.
exact 0 "oklch(50% 0 0) on #ffffff: 6.00:1 AA:pass AAA:fail" "oklch(50% 0 0)" "#ffffff"
exact 0 "#636363 on #ffffff: 6.01:1 AA:pass AAA:fail" "#636363" "#ffffff"

# 14. Black in oklch: the same 0 luminance the hex form gives, so 21.00:1 on white.
exact 0 "oklch(0% 0 0) on #ffffff: 21.00:1 AA:pass AAA:pass" "oklch(0% 0 0)" "#ffffff"

# 15. An oklch pair with no chroma against itself is 1.00:1 and fails AA.
exact 1 "oklch(50% 0 0) on oklch(50% 0 0): 1.00:1 AA:fail AAA:fail" "oklch(50% 0 0)" "oklch(50% 0 0)"

# 16. A bad oklch string is a parse error, not a zero: exit 2.
check 2 "cannot parse colour" "oklch(" "#fff"

# 17. Chromatic hex: one channel each, so a swapped or averaged 0.2126/0.7152/0.0722 weight shows.
# The three ratios are the published WCAG values for pure red, green #008000 and blue on white.
exact 1 "#ff0000 on #ffffff: 4.00:1 AA:fail AAA:fail" "#ff0000" "#ffffff"
exact 0 "#008000 on #ffffff: 5.14:1 AA:pass AAA:fail" "#008000" "#ffffff"
exact 0 "#0000ff on #ffffff: 8.59:1 AA:pass AAA:pass" "#0000ff" "#ffffff"

# 18. Chromatic oklch, inside the sRGB gamut so no clamping hides the hue: 6.08:1 (checked against
# Ottosson's Oklab matrices). The same L and C at hue 240 gives 5.95:1, so hue in degrees is pinned.
exact 0 "oklch(50% 0.05 60) on #ffffff: 6.08:1 AA:pass AAA:fail" "oklch(50% 0.05 60)" "#ffffff"
exact 0 "oklch(50% 0.05 240) on #ffffff: 5.95:1 AA:pass AAA:fail" "oklch(50% 0.05 240)" "#ffffff"

if [ "$fail" = 0 ]; then echo "test-contrast-ratio.sh: ok ($n cases)"; fi
exit "$fail"
