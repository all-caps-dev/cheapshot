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
#   codex: the default instance's home (~/.codex), then the shadow home of each
#          other instance folder under providers/codex/ (a folder named codex is the
#          default instance and is skipped). T3 makes shadow/ when the instance first
#          runs, so a missing one is said to be not created yet. Whether config is read
#          from a shadow home is checked live first (CHE-797), so nothing is installed
#          into it yet.
#
# Exit codes: 0 plan printed; 1 agy found no provider folders, or a provider folder
# could not be read; 2 usage; 3 --apply refused.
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
# Drop trailing slashes so paths print without "//"; "/" itself stays, and joins as
# "" so it gives /providers, not //providers.
while [ "$t3home" != "/" ] && [ "${t3home%/}" != "$t3home" ]; do
  t3home=${t3home%/}
done
t3root=${t3home%/}

# check_readable <dir>: an existing provider, instance or config folder that cannot be listed
# would look empty or missing to the tests below, so fail on it instead of printing a wrong plan
# (bot review fix: an unreadable <id>/ folder used to give "would write" over an existing
# plugins.json, or "not created yet" for an existing shadow home, with exit 0).
check_readable() {
  if [ -d "$1" ] && { [ ! -r "$1" ] || [ ! -x "$1" ]; }; then
    printf '%s\n' "cannot read $1: check its permissions" >&2
    exit 1
  fi
}

if [ "$apply" -eq 1 ]; then
  echo "--apply is not built yet: it waits on the live T3 check (CHE-800 agy, CHE-797 Codex); nothing written."
  exit 3
fi

case "$host" in
  agy)
    base="$t3root/providers/antigravity"
    check_readable "$base"
    found=0
    if [ -d "$base" ]; then
      for d in "$base"/*/; do
        [ -d "$d" ] || continue
        found=1
        check_readable "${d%/}"
        check_readable "${d%/}/config"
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
    base="$t3root/providers/codex"
    check_readable "$base"
    # The default instance needs no folder here, so codex always has a plan and exits 0.
    printf '%s\n' "codex: the default instance (id codex) reads ~/.codex, or the home path T3 is given for it; install there as for the CLI"
    if [ -d "$base" ]; then
      for d in "$base"/*/; do
        [ -d "$d" ] || continue
        id=${d%/}
        id=${id##*/}
        # A folder named codex is the default instance, already covered above.
        [ "$id" = "codex" ] && continue
        check_readable "${d%/}"
        if [ -d "${d}shadow" ]; then
          printf '%s\n' "codex: instance $id runs with CODEX_HOME=${d}shadow, an auth overlay over the shared home; whether config is read there waits on CHE-797"
        else
          printf '%s\n' "codex: instance $id will run with CODEX_HOME=${d}shadow, not created yet (T3 makes it when the instance first runs), an auth overlay over the shared home; whether config is read there waits on CHE-797"
        fi
      done
    fi
    ;;
esac
