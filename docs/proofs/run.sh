#!/bin/sh
# POSIX sh. Checks every proof in this folder. Needs `lean` (4.37), `python3` with z3-solver (5.5) and
# `tlc` (TLA+ tools) on PATH. Takes about a minute. Not part of CI, whose runners do not have the tools.
set -u
cd "$(dirname "$0")" || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/cheapshot-proofs.XXXXXX") || exit 1; trap 'rm -rf "${T:?}"' EXIT
for t in lean python3 tlc; do command -v "$t" >/dev/null || { echo "missing: $t"; exit 2; }; done

# gate <name> <request ids> <one at a time?> <cap> <invariants>: one TLC run on VisionGate.tla
gate() {
  mkdir "$T/$1"; cp VisionGate.tla "$T/$1/"
  printf 'SPECIFICATION Spec\nCONSTANTS Req = {%s} WedgeRun = 2 StuckCap = %s Serial = %s\nINVARIANTS %s\nCHECK_DEADLOCK FALSE\n' \
    "$2" "$4" "$3" "$5" >"$T/$1/VisionGate.cfg"
  ( cd "$T/$1" && tlc -workers 2 VisionGate.tla >"$T/$1.out" 2>&1 )
}
ALL="NeverNegative StuckIsExact RunOutIsExact RefusalHasOneOut NoValueAfterDeadline"
# A theorem left unfinished (`sorry`) is only a warning, so warnings are errors here.
lean -DwarningAsError=true Cheapshot.lean >"$T/lean1.out" 2>&1 & p1=$!
lean -DwarningAsError=true SortOrder.lean >"$T/lean2.out" 2>&1 & p2=$!
python3 MaskerGeometry.py >"$T/z3.out" 2>&1 & p3=$!
gate serial "1, 2, 3, 4, 5, 6, 7, 8" TRUE 4 "$ALL CapSerial" & p4=$!
gate together "1, 2, 3, 4, 5" FALSE 4 "$ALL" & p5=$!
gate together-cap "1, 2, 3, 4, 5" FALSE 4 CapSerial & p6=$!
gate no-cap "1, 2, 3, 4, 5, 6, 7, 8" TRUE 100 AtMostFour & p7=$!

bad=0
say() { if [ "$2" = 0 ]; then echo "ok    $1"; else echo "FAIL  $1"; bad=1; cat "$3"; fi; }
# holds <pid> <name> <label>: TLC tried every state and found nothing.
holds() { wait "$1"; r=$?; grep -q 'No error has been found' "$T/$2.out" || r=1; say "$3" "$r" "$T/$2.out"; }
# breaks <pid> <name> <invariant> <label>: TLC must stop on this invariant (its status for that is 12).
breaks() { wait "$1"; r=$?; [ "$r" = 12 ] && grep -q "Invariant $3 is violated" "$T/$2.out"; say "$4" $? "$T/$2.out"; }
! grep -nE '^ *(private |protected )*axiom ' ./*.lean >"$T/axioms.out"; say "no made-up axioms in the Lean files" $? "$T/axioms.out"
wait $p1; say "Cheapshot.lean" $? "$T/lean1.out"
wait $p2; say "SortOrder.lean" $? "$T/lean2.out"
wait $p3; r=$?; cat "$T/z3.out"; say "MaskerGeometry.py, each claim above as expected" $r /dev/null
holds $p4 serial "VisionGate.tla, 8 requests one at a time"
holds $p5 together "VisionGate.tla, 5 requests together"
breaks $p6 together-cap CapSerial "VisionGate.tla, requests together pass the cap: the known counterexample"
breaks $p7 no-cap AtMostFour "VisionGate.tla, without the cap 8 requests do get 5 stuck, so the run above tests it"
exit "$bad"
