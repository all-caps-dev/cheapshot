#!/bin/sh
# t3-install-helper.sh (CHE-826): print the plan for a cheapshot install into a T3
# Code provider home, and write nothing. T3 gives each provider its own home under
# providers/<provider>/<id>/, so a plugin installed for the desktop app does not
# reach T3 Code by itself.
#
#   agy:   each providers/antigravity/<id>/config/plugins.json this would write or
#          extend with entries: [{"path": "~/.gemini/config/plugins"}]
#   codex: each providers/codex/<id> home found; CODEX_HOME must be checked first
#          (CHE-797), so nothing is installed into it yet.
#
# --apply is refused until the live T3 check confirms the paths (CHE-800 agy,
# CHE-797 Codex).
set -u

usage() {
  echo "usage: t3-install-helper.sh --host agy|codex --t3-home <dir> [--apply]" >&2
  exit 2
}

host=
t3home=
apply=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --host)
      [ "$#" -ge 2 ] || usage
      host=$2
      shift 2
      ;;
    --host=*)
      host=${1#--host=}
      shift
      ;;
    --t3-home)
      [ "$#" -ge 2 ] || usage
      t3home=$2
      shift 2
      ;;
    --t3-home=*)
      t3home=${1#--t3-home=}
      shift
      ;;
    --apply)
      apply=1
      shift
      ;;
    *)
      usage
      ;;
  esac
done

[ -n "$host" ] || usage
[ -n "$t3home" ] || usage
case "$host" in
  agy|codex) ;;
  *) usage ;;
esac
[ -d "$t3home" ] || usage

if [ "$apply" -eq 1 ]; then
  echo "--apply is not built yet: it waits on the live T3 check (CHE-800 agy, CHE-797 Codex); nothing written."
  exit 3
fi

case "$host" in
  agy)
    base="$t3home/providers/antigravity"
    found=0
    if [ -d "$base" ]; then
      for d in "$base"/*/; do
        [ -d "$d" ] || continue
        found=1
        file="${d%/}/config/plugins.json"
        if [ -f "$file" ]; then
          printf '%s\n' "agy: would extend $file with entries [{\"path\": \"~/.gemini/config/plugins\"}]"
        else
          printf '%s\n' "agy: would write $file with entries [{\"path\": \"~/.gemini/config/plugins\"}]"
        fi
      done
    fi
    if [ "$found" -eq 0 ]; then
      printf '%s\n' "no provider folders found under $base"
      exit 1
    fi
    ;;
  codex)
    base="$t3home/providers/codex"
    found=0
    if [ -d "$base" ]; then
      for d in "$base"/*/; do
        [ -d "$d" ] || continue
        found=1
        printf '%s\n' "codex: found home ${d%/}; CODEX_HOME must be checked before installing into it (CHE-797)"
      done
    fi
    if [ "$found" -eq 0 ]; then
      printf '%s\n' "no provider folders found under $base"
      exit 1
    fi
    ;;
esac
