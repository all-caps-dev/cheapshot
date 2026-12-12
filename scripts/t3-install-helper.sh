#!/bin/sh
# t3-install-helper.sh (CHE-826): print the plan for a cheapshot install into a T3
# Code provider home, and write nothing. T3 gives Antigravity its own home under
# providers/antigravity/<id>/, so a plugin installed for the desktop app does not
# reach T3 Code by itself. Codex differs (read from T3 Code 0.1.15's bundle,
# resolveManagedCodexHomeLayout and resolveCodexHomeLayout): the default instance,
# id codex, sets no CODEX_HOME unless T3 is given a home path for it, so it reads
# ~/.codex; any other instance runs with CODEX_HOME=providers/codex/<id>/shadow, an
# auth overlay over the shared home.
#
#   agy:   each providers/antigravity/<id>/config/plugins.json this would write or
#          extend with entries: [{"path": "~/.gemini/config/plugins"}]
#   codex: the default instance's home (~/.codex), then each
#          providers/codex/<id>/shadow found; whether config is read from a shadow
#          home is checked live first (CHE-797), so nothing is installed into it yet.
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
    # The default instance needs no folder here, so codex always has a plan and exits 0.
    printf '%s\n' "codex: the default instance (id codex) reads ~/.codex, or the home path T3 is given for it; install there as for the CLI"
    base="$t3home/providers/codex"
    if [ -d "$base" ]; then
      for d in "$base"/*/; do
        [ -d "$d" ] || continue
        id=${d%/}
        id=${id##*/}
        printf '%s\n' "codex: instance $id runs with CODEX_HOME=${d}shadow, an auth overlay over the shared home; whether config is read there waits on CHE-797"
      done
    fi
    ;;
esac
