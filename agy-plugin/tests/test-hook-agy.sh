#!/bin/sh
# Offline tests for the agy read hook (scripts/cheapshot-read-agy.sh). No agy, no Vision: the
# binary is the Claude plugin's fake (plugin/tests/fake-bin/cheapshot). Inputs are our own
# fixtures built to the documented PreToolUse shape (tests/SOURCE.md).
# HOOK_SH picks the shell that runs the hook: HOOK_SH=dash dash agy-plugin/tests/test-hook-agy.sh
# pass and fail always return 0, so "A && pass || fail" is safe here.
# shellcheck disable=SC2015,SC2016
set -u
here=$(cd "$(dirname "$0")" && pwd)
hook="$here/../scripts/cheapshot-read-agy.sh"
fake="$here/../../plugin/tests/fake-bin"
fx="$here/fixtures"
HOOK_SH=${HOOK_SH:-sh}
fails=0
count=0
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
pass() { count=$((count + 1)); echo "ok  $1"; }
fail() { count=$((count + 1)); echo "FAIL $1"; fails=$((fails + 1)); }
command -v jq >/dev/null 2>&1 || { echo "FAIL jq is needed to run these tests"; exit 1; }

# A folder whose only command is jq: PATH for the "no binary" cases, since the jq on a Mac often
# sits next to a real cheapshot in /opt/homebrew/bin.
jqdir="$ROOT/jq-only"; mkdir "$jqdir"; ln -s "$(command -v jq)" "$jqdir/jq"
# A folder with every /bin and /usr/bin command except jq, for the "no jq" case.
nojq="$ROOT/no-jq"; mkdir "$nojq"
for d in /bin /usr/bin; do
  for c in "$d"/*; do
    n=${c##*/}
    [ "$n" = jq ] && continue
    [ -e "$nojq/$n" ] || ln -s "$c" "$nojq/$n" 2>/dev/null
  done
done

fresh() {
  T=$(mktemp -d "$ROOT/case.XXXXXX")
  export FAKE_LOG="$T/argv.log"
  : > "$FAKE_LOG"
}

# Hook input from a fixture: $1 fixture, $2 path, $3 cwd (default $T). Paths go through jq, so any
# character survives.
from_fixture() {
  jq -c --arg p "$2" --arg c "${3:-$T}" '
    walk(if type == "string" then gsub("__PATH__"; $p) | gsub("__CWD__"; $c) else . end)' "$fx/$1"
}
read_in() { from_fixture pretooluse-read_file.json "$@"; }
view_in() { from_fixture pretooluse-view_file-absolutepath.json "$@"; }
# read_file with the optional range arguments and every common field of the web hooks doc
# (tests/SOURCE.md, "Web docs"): StartLine, EndLine, ByteOffset, rootConversationId.
ranged_in() { from_fixture pretooluse-read_file-ranged.json "$@"; }

# Runs the hook with $1 on stdin and the rest as VAR=value. $out and $code stay set here, and
# $T/stdout keeps the raw bytes (a command substitution would drop a stray newline).
# The Homebrew fallback is off, so a real cheapshot on this Mac never answers a test.
run() {
  json=$1; shift
  printf '%s' "$json" | env -u CHEAPSHOT_BIN PATH="$fake:$PATH" CHEAPSHOT_TEST_NO_BREW=1 "$@" "$HOOK_SH" "$hook" >"$T/stdout" 2>"$T/stderr"; code=$?
  out=$(cat "$T/stdout")
}
# The same with no cheapshot on PATH at all: only jq and the system folders.
run_nobin() {
  json=$1; shift
  printf '%s' "$json" | env -u CHEAPSHOT_BIN PATH="$jqdir:/usr/bin:/bin" CHEAPSHOT_TEST_NO_BREW=1 "$@" "$HOOK_SH" "$hook" >"$T/stdout" 2>"$T/stderr"; code=$?
  out=$(cat "$T/stdout")
}

# The output contract, checked on every case: exit 0, and either no output at all (no opinion)
# or exactly one {decision: "deny", reason: <non-empty string>}. Never {}: agy 1.5.28 reads a
# reply with no decision as an empty decision and denies the read (live test, 2026-12-10).
# No reason names a way around the hook.
contract() {
  if [ "$code" != 0 ]; then fail "$1: exit $code (want 0)"; return 1; fi
  [ -s "$T/stdout" ] || return 0
  if ! printf '%s' "$out" | jq -s -e '
      length == 1 and (.[0] | type) == "object"
      and (.[0] | keys) == ["decision", "reason"] and .[0].decision == "deny"
      and (.[0].reason | type) == "string" and (.[0].reason | length) > 0' >/dev/null 2>&1; then
    fail "$1: output breaks the contract: $out"; return 1
  fi
  case "$out" in
    *CHEAPSHOT_PASSTHROUGH*|*"cheapshot allow"*|*"cheapshot mask"*) fail "$1: reason names a bypass: $out"; return 1 ;;
  esac
  return 0
}
reason() { printf '%s' "$out" | jq -r '.reason // empty'; }
# $1 label, $2 the substring the reason must hold.
want_deny() {
  contract "$1" || return
  case "$(reason)" in *"$2"*) pass "$1" ;; *) fail "$1: reason lacks \"$2\": $out" ;; esac
}
# No opinion is empty stdout: zero bytes, not even a newline.
want_pass() {
  contract "$1" || return
  [ "$(wc -c < "$T/stdout" | tr -d ' ')" = 0 ] && pass "$1" || fail "$1: want no output, got $(od -c < "$T/stdout" | head -3)"
}
log_has() { grep -qF -- "$1" "$FAKE_LOG"; }
calls() { wc -l < "$FAKE_LOG" | tr -d ' '; }

png() { printf '\211PNG\r\n\032\n\000\000\000\rIHDR' > "$1"; }
jpeg() { printf '\377\330\377\340\000\020JFIF\000' > "$1"; }
pdf() { printf '%%PDF-1.7\n%%fake\n' > "$1"; }
mp4() { printf '\000\000\000\030ftypisom\000\000\002\000' > "$1"; }
mkv() { printf '\032\105\337\243\237\102\206\201' > "$1"; }

# ---- Images ------------------------------------------------------------------------------------
fresh; png "$T/shot.png"
run "$(read_in "$T/shot.png")"
want_deny "png via read_file returns the text" "hello world"
want_deny "png reply has the savings line" "cheapshot: 1018 image tokens -> 37 text tokens"
# `cheapshot redaction off`: the text is as read, so the reply must not call it redacted.
fresh; png "$T/shot.png"
run "$(read_in "$T/shot.png")" FAKE_RAW='{"version":"0.7.4","redacted":false,"redaction_switch":"off","results":[{"file":"s","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"lines":[]}],"image_tokens":1018,"text_tokens":9}'
want_deny "redaction off: the text goes on" "key plain-value"
want_deny "redaction off: the model is told" "Redaction is OFF (cheapshot redaction off), so this text is not redacted"
case "$(reason)" in *"its redacted text"*) fail "redaction off: the text is called redacted" ;; *) pass "redaction off: the text is not called redacted" ;; esac
# The reply must say redacted: true, or name the switch. Not redacted without it, or the two
# contradicting each other, is denied with none of the text.
for raw in '{"version":"0.7.4","redacted":false,"results":[{"file":"/tmp/shot.png","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"image_tokens":1018,"text_tokens":9,"lines":[]}],"image_tokens":1018,"text_tokens":9}' '{"version":"0.7.4","redacted":true,"redaction_switch":"off","results":[{"file":"/tmp/shot.png","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"image_tokens":1018,"text_tokens":9,"lines":[]}],"image_tokens":1018,"text_tokens":9}'; do
  fresh; png "$T/shot.png"
  run "$(read_in "$T/shot.png")" FAKE_RAW="$raw"
  want_deny "redaction not confirmed: denied" "did not confirm the text was redacted"
  case "$(reason)" in *plain-value*) fail "redaction not confirmed: the text got through" ;; *) pass "redaction not confirmed: no text in the reply" ;; esac
done
fresh; png "$T/shot.png"
run "$(read_in "$T/shot.png")" FAKE_RAW='{"version":"0.7.4","redacted":true,"results":[{"file":"/tmp/shot.png","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"image_tokens":1018,"text_tokens":9,"lines":[]}],"image_tokens":1018,"text_tokens":9}'
want_deny "redaction on: the text goes on as redacted" "its redacted text"
# An empty read is denied as before, and the reply still says redaction is off.
fresh; png "$T/shot.png"
run "$(read_in "$T/shot.png")" FAKE_RAW='{"version":"0.7.4","redacted":false,"redaction_switch":"off","results":[{"file":"/tmp/shot.png","text":"","redactions":{},"ocr_status":"empty","retried":true,"lines":[]}],"image_tokens":1018,"text_tokens":0}'
want_deny "redaction off, empty read: says so" "Redaction is OFF."
fresh; png "$T/shot.png"
run "$(read_in "$T/shot.png")"
want_deny "png reply has the read_file marker" "[cheapshot agy hook, tool: read_file]"
log_has "--via read_hook --all-rules --no-text-files --session 0b6f3c1e-fixture-conversation --json --stats $T/shot.png" &&
  pass "binary gets the full flag set and the path after --" || fail "binary argv: $(cat "$FAKE_LOG")"

fresh; png "$T/shot.png"
run "$(view_in "$T/shot.png")"
want_deny "png via view_file (AbsolutePath) returns the text" "hello world"
want_deny "view_file marker" "[cheapshot agy hook, tool: view_file]"

fresh; png "$T/notes.txt"
run "$(read_in "$T/notes.txt")"
want_deny "PNG bytes named .txt are read as an image" "hello world"

fresh; png "$T/noext"
run "$(read_in "$T/noext")"
want_deny "extensionless PNG is read as an image" "hello world"

fresh; jpeg "$T/photo"
run "$(read_in "$T/photo")"
want_deny "extensionless JPEG is read as an image" "hello world"

for sig in 'ICO:\000\000\001\000\001\000' 'PSD:8BPS\000\001' 'JXL:\377\012\000' 'avio:\000\000\000\030ftypavio' 'MiHE:\000\000\000\030ftypMiHE'; do
  fresh
  # shellcheck disable=SC2059  # the octal escapes are the point
  printf "${sig#*:}" > "$T/blob"
  run "$(read_in "$T/blob")"
  want_deny "extensionless ${sig%%:*} is read as an image" "hello world"
done

# ---- Missing paths: passed only when absolute and not media ------------------------------------
fresh
run "$(read_in "$T/missing.png")"; want_deny "a missing .png is denied" "was not found"
run "$(read_in "file://$T/shot.png")"; want_deny "a file:// URL is denied" "was not found"
mkdir "$T/ws"
run "$(read_in "nope.txt" "$T/ws")"; want_deny "a missing relative path is denied" "plain absolute"
run "$(read_in "~nobody/x")"; want_deny "a ~user path that is not there is denied" "was not found"
png "$T/shot.png"
for odd in "$T/shot.png/" "$T/shot.png/." "$T/shot.png/x/.." "$T/shot.png "; do
  run "$(read_in "$odd")"; want_deny "an absolute path not in normal form is denied: [$odd]" "was not found"
done
[ "$(calls)" = 0 ] && pass "missing paths never run the binary" || fail "missing ran the binary"

fresh; png "$T/real.png"; ln -s "$T/real.png" "$T/link"
run "$(read_in "$T/link")"
want_deny "symlink to an image is read" "hello world"
case "$(cat "$FAKE_LOG")" in *"/real.png") pass "symlink: binary gets the target" ;; *) fail "symlink argv: $(cat "$FAKE_LOG")" ;; esac

fresh; printf 'not really an image' > "$T/fake.png"
run "$(read_in "$T/fake.png")" FAKE_EXIT=1
want_deny "text named .png goes to the binary and its failure denies" "could not read"

# ---- PDFs --------------------------------------------------------------------------------------
fresh; pdf "$T/doc.bak"
run "$(read_in "$T/doc.bak")"
want_deny ".bak holding PDF bytes is denied" "does not end in .pdf"
[ "$(calls)" = 0 ] && pass ".bak PDF: binary not run" || fail ".bak PDF: binary ran: $(cat "$FAKE_LOG")"

fresh; pdf "$T/one.pdf"
run "$(read_in "$T/one.pdf")" FAKE_PAGES=1
want_deny "1-page PDF returns the text" "Quarterly notes"
log_has "--json --no-ledger --pages 1-1 $T/one.pdf" && pass "PDF page probe writes no ledger line" || fail "PDF probe argv: $(cat "$FAKE_LOG")"
[ "$(calls)" = 2 ] && pass "1-page PDF: probe then read" || fail "1-page PDF: $(calls) calls"

fresh; pdf "$T/big.pdf"
run "$(read_in "$T/big.pdf")" FAKE_PAGES=25
want_deny "25-page PDF is denied naming cheapshot_ocr" "cheapshot_ocr"
want_deny "25-page PDF names pages 1-5" "\"1-5\""
[ "$(calls)" = 1 ] && pass "25-page PDF: probe only" || fail "25-page PDF: $(calls) calls"

for pc in 25.0 1e5; do
  fresh; pdf "$T/big.pdf"
  run "$(read_in "$T/big.pdf")" FAKE_PAGES=$pc
  want_deny "a page count written $pc is still over 20 and denied" "cheapshot_ocr"
  [ "$(calls)" = 1 ] && pass "page count $pc: probe only" || fail "page count $pc: $(calls) calls"
done

fresh; pdf "$T/report.pdf"; ln -s "$T/report.pdf" "$T/shot.png"
run "$(read_in "$T/shot.png")" FAKE_PAGES=25
want_deny "image-named link to a 25-page PDF is denied" "has 25 pages"
run "$(read_in "$T/shot.png")" FAKE_PAGES=3
want_deny "image-named link to a short PDF is read as a PDF" "Quarterly notes"

# ---- Video -------------------------------------------------------------------------------------
fresh; mp4 "$T/screen.mp4"
run "$(read_in "$T/screen.mp4")"
want_deny ".mp4 is denied naming cheapshot_video" "cheapshot_video"
fresh; mkv "$T/screen.mkv"
run "$(read_in "$T/screen.mkv")"
want_deny ".mkv is denied naming cheapshot_video" "cheapshot_video"
fresh; mp4 "$T/clip"
run "$(read_in "$T/clip")"
want_deny "MP4 bytes with no extension are denied as video" "cheapshot_video"
[ "$(calls)" = 0 ] && pass "video: binary not run" || fail "video: binary ran"

# ---- Not media: no opinion ---------------------------------------------------------------------
fresh; printf 'plain text\n' > "$T/a.txt"
run "$(read_in "$T/a.txt")"; want_pass "plain .txt passes"
printf 'import Foundation\n' > "$T/a.swift"
run "$(read_in "$T/a.swift")"; want_pass ".swift passes"
mkdir "$T/dir.png"
run "$(read_in "$T/dir.png")"; want_pass "a folder passes, even with an image name"
run "$(read_in "$T/missing.txt")"; want_pass "a missing absolute non-media path passes"
[ "$(calls)" = 0 ] && pass "pass-through cases never run the binary" || fail "pass-through ran the binary"
run "$(read_in "$T/a.txt" | jq -c '.toolCall.name = "run_command"')"; want_pass "a tool other than the two reads passes"
# Regression, live test 2026-12-10 (agy 1.5.28): {} was read as an empty decision and every text
# read was denied with an empty reason. The four files from that run must print zero bytes.
fresh; mkdir -p "$T/ws/mcp"
printf 'notes\n' > "$T/ws/notes.txt"; printf '# list\n' > "$T/ws/CHECKLIST.md"
printf -- '---\nname: x\n---\n' > "$T/ws/SKILL.md"; printf '{"a":1}\n' > "$T/ws/mcp/ledger.json"
for f in notes.txt CHECKLIST.md SKILL.md mcp/ledger.json; do
  run "$(read_in "$T/ws/$f" "$T/ws")"; want_pass "regression: $f prints nothing (not {})"
  run "$(view_in "$T/ws/$f" "$T/ws")"; want_pass "regression: view_file $f prints nothing"
done
[ "$(calls)" = 0 ] && pass "regression: text reads never run the binary" || fail "regression: binary ran"

# ---- Range arguments (CHE-878) -------------------------------------------------------------------
# The web hooks doc gives read_file optional StartLine, EndLine and ByteOffset. A range never lets
# pixels through: an image is still read whole and denied with its text, and a text file still
# gets no opinion at all (zero bytes), whatever the range says.
fresh; png "$T/shot.png"; printf 'plain text\n' > "$T/a.txt"
run "$(ranged_in "$T/shot.png")"
want_deny "ranged read_file on a png is still denied with the text" "hello world"
log_has "--json --stats $T/shot.png" && pass "ranged read: the whole image goes to the binary" || fail "ranged argv: $(cat "$FAKE_LOG")"
log_has "--pages" && fail "ranged read: a line range became a page range: $(cat "$FAKE_LOG")" || pass "ranged read: no page range from line arguments"
n=$(calls); run "$(ranged_in "$T/a.txt")"; want_pass "ranged read_file on text prints nothing"
[ "$(calls)" = "$n" ] && pass "ranged read on text never runs the binary" || fail "ranged text read ran the binary: $(cat "$FAKE_LOG")"
run "$(ranged_in "$T/shot.png" | jq -c 'del(.rootConversationId, .transcriptPath, .artifactDirectoryPath, .lastUserInput, .stepIdx, .toolCall.id)')"
want_deny "optional common fields missing: png still denied" "hello world"

# ---- Paths -------------------------------------------------------------------------------------
fresh; mkdir "$T/ws"; png "$T/ws/rel.png"
run "$(read_in "rel.png" "$T/ws")"
want_deny "relative Path resolves against cwd" "hello world"
log_has "--stats $T/ws/rel.png" && pass "relative path reaches the binary as absolute" || fail "relative argv: $(cat "$FAKE_LOG")"

fresh; png "$T/my shot.png"
run "$(read_in "$T/my shot.png")"
want_deny "path with a space" "hello world"
log_has "--stats $T/my shot.png" && pass "space survives to argv" || fail "space argv: $(cat "$FAKE_LOG")"

fresh; nnbsp=$(printf '\342\200\257')
png "$T/Screenshot 9.41${nnbsp}PM.png"
run "$(read_in "$T/Screenshot 9.41${nnbsp}PM.png")"
want_deny "path with U+202F (macOS screenshot name)" "hello world"

fresh; mkdir "$T/ws"; png "$T/ws/-dash.png"
run "$(read_in "-dash.png" "$T/ws")"
want_deny "relative path with a leading dash" "hello world"
log_has "--stats $T/ws/-dash.png" && pass "leading dash stays a path" || fail "dash argv: $(cat "$FAKE_LOG")"
grep -qF -- " -- " "$FAKE_LOG" && fail "a -- reached the binary: $(cat "$FAKE_LOG")" || pass "no -- before the absolute path (older binaries refuse it)"

fresh; mkdir "$T/ws"; png "$T/ws/rel.png"
run "$(read_in "rel.png" "ws")"
want_deny "relative Path with a non-absolute cwd is denied, not passed" "no absolute cwd"

fresh; png "$T/x.png"
run "$(read_in "$T/x.png" | jq -c '.toolCall.args = {AbsolutePath: .toolCall.args.Path}')"
want_deny "AbsolutePath is the fallback for read_file" "hello world"

# ---- Bad input ---------------------------------------------------------------------------------
fresh; png "$T/x.png"
run "$(from_fixture claude-shaped.json "$T/x.png")"; want_deny "Claude Code shaped input denies" "no toolCall"
run ""; want_deny "empty stdin denies" "no input"
run '{"toolCall":{"name":"read_file","args":{"Pa'; want_deny "truncated stdin denies" "not one JSON object"
run '[1,2]'; want_deny "non-object stdin denies" "not one JSON object"
run '{"a":1}{"b":2}'; want_deny "two objects deny" "not one JSON object"
run "$(read_in "$T/x.png" | jq -c '.toolCall.args.Path = 5')"; want_deny "non-string Path denies" "no usable path"
run "$(read_in "$T/x.png" | jq -c '.toolCall.args.Path = ""')"; want_deny "empty Path denies" "no usable path"
run "$(read_in "$T/x.png" | jq -c 'del(.toolCall.args)')"; want_deny "missing args denies" "no usable path"
run "$(read_in "$T/x.png" | jq -c 'del(.toolCall.name)')"; want_deny "missing tool name denies" "no tool name"

# ---- Environment -------------------------------------------------------------------------------
fresh; png "$T/x.png"
read_in "$T/x.png" | env PATH="$nojq:$fake" "$HOOK_SH" "$hook" >"$T/stdout" 2>/dev/null; code=$?; out=$(cat "$T/stdout")
want_deny "no jq: static deny" "jq is not installed"
printf 'plain\n' > "$T/a.txt"
read_in "$T/a.txt" | env PATH="$nojq:$fake" "$HOOK_SH" "$hook" >"$T/stdout" 2>/dev/null; code=$?; out=$(cat "$T/stdout")
want_deny "no jq: even a text read is denied (fail closed)" "jq is not installed"

# ---- Binary failures ---------------------------------------------------------------------------
fresh; png "$T/x.png"
run_nobin "$(read_in "$T/x.png")"
want_deny "binary missing denies" "binary not found"
run_nobin "$(read_in "$T/x.png")" CHEAPSHOT_BIN="$fake/cheapshot"
want_deny "CHEAPSHOT_BIN is used when PATH has no binary" "hello world"
run_nobin "$(read_in "$T/x.png")" CHEAPSHOT_BIN="$T/x.png"
want_deny "a non-executable CHEAPSHOT_BIN is ignored" "binary not found"
cp "$fake/cheapshot" "$T/cheapshot"
here_was=$PWD; cd "$T" || exit 1
run_nobin "$(read_in "$T/x.png")" CHEAPSHOT_BIN=cheapshot
cd "$here_was" || exit 1
want_deny "a relative CHEAPSHOT_BIN is ignored" "binary not found"
run "$(read_in "$T/x.png")" FAKE_EXIT=1
want_deny "binary exit 1 denies" "exit 1"
run "$(read_in "$T/x.png")" FAKE_RAW='garbage, not json'
want_deny "garbage output denies" "output was not JSON"
run "$(read_in "$T/x.png")" FAKE_RAW='{"results":5}'
want_deny "results not an array denies" "no results array"
run "$(read_in "$T/x.png")" FAKE_RAW='{"results":[]}'
want_deny "empty results denies" "no results"
run "$(read_in "$T/x.png")" FAKE_PARTIAL=1
want_deny "one good result plus one error denies" "could not read"
run "$(read_in "$T/x.png")" FAKE_RAW='{"results":[{"file":"x","text":"hi","lines":[],"error":"boom"}]}'
want_deny "a result with an error denies" "reported an error"

fresh; png "$T/x.png"
t0=$(date +%s)
run "$(read_in "$T/x.png")" FAKE_SLEEP=30 FAKE_PIDS="$T/pids" CHEAPSHOT_TEST_HOOK_BUDGET=2
t1=$(date +%s)
want_deny "a hung binary is stopped and the read denied" "timed out after 2s"
[ $((t1 - t0)) -lt 10 ] && pass "hang: hook returned in $((t1 - t0))s" || fail "hang: took $((t1 - t0))s"
sleep 1
alive=0
if [ -s "$T/pids" ]; then
  for p in $(head -1 "$T/pids"); do kill -0 "$p" 2>/dev/null && alive=1; done
fi
grep -qx "done" "$T/pids" 2>/dev/null && alive=1
[ "$alive" = 0 ] && pass "hang: binary and its child were killed" || fail "hang: a child survived: $(cat "$T/pids")"

fresh; png "$T/x.png"
run "$(read_in "$T/x.png")" CHEAPSHOT_TEST_HOOK_BUDGET=500 FAKE_SLEEP=1
want_deny "a larger test budget is ignored (only shrinks)" "hello world"
grep -q '"$CHEAPSHOT_TEST_HOOK_BUDGET" -lt "$budget"' "$hook" && grep -q '"$CHEAPSHOT_TEST_HOOK_BUDGET" -lt "$pdf_budget"' "$hook" &&
  pass "budget overrides can only shrink" || fail "budget clamp not found in the hook"

# ---- Policy ------------------------------------------------------------------------------------
fresh; png "$T/x.png"
run "$(read_in "$T/x.png")" FAKE_EMPTY_TEXT=1
want_deny "blank OCR denies (no pass-through of a photo)" "no text found"
run "$(read_in "$T/x.png")" CHEAPSHOT_PASSTHROUGH=1 FAKE_EXIT=1
want_deny "CHEAPSHOT_PASSTHROUGH=1 does not let a failed read through" "exit 1"
run "$(read_in "$T/x.png")" CHEAPSHOT_PASSTHROUGH=1
want_deny "CHEAPSHOT_PASSTHROUGH=1 still gets text, not pixels" "hello world"
run "$(read_in "$T/x.png")" FAKE_RAW='{"results":[{"file":"x","text":"some words","ocr_status":"empty","retried":false}]}'
want_deny "ocr_status empty with text denies" "OCR status empty"
run "$(read_in "$T/x.png")" FAKE_RAW='{"results":[{"file":"x","text":"some words","ocr_status":"weird","retried":false}]}'
want_deny "unknown ocr_status denies" "OCR status weird"
run "$(read_in "$T/x.png")" FAKE_RAW='{"results":[{"file":"x","text":"words","ocr_status":"ok","retried":"yes"}]}'
want_deny "non-boolean retried denies" "unknown OCR status"
run "$(read_in "$T/x.png")" FAKE_RAW='{"results":[{"file":"x","text":"retried words","ocr_status":"ok","retried":true}],"image_tokens":900,"text_tokens":5}'
want_deny "ocr_status ok after a retry returns the text" "retried words"

long=$(jq -n -c '{results: [{file: "x", text: ("a" * 30000), lines: []}], image_tokens: 50000, text_tokens: 7500}')
run "$(read_in "$T/x.png")" FAKE_RAW="$long"
want_deny "a reply over 24,000 characters is cut" "cut at the 24,000-character reply limit"
n=$(printf '%s' "$out" | jq '.reason | length')
[ "$n" -le 24000 ] && pass "cut reply is $n characters (cap 24000)" || fail "cut reply is $n characters"
want_deny "cut reply keeps the savings line" "50000 image tokens -> 7500 text tokens"

# ---- Older binaries ----------------------------------------------------------------------------
fresh; png "$T/x.png"
run "$(read_in "$T/x.png")" FAKE_OLD=1 FAKE_NOSESSION=1 FAKE_NOVIA=1
want_deny "flags an older binary rejects are dropped one at a time" "hello world"
[ "$(calls)" = 4 ] && pass "older binary: three refusals then a read" || fail "older binary: $(calls) calls"
fresh; png "$T/x.png"
run "$(read_in "$T/x.png")" FAKE_NOTEXT=1
want_deny "binary without --no-text-files still reads an image result" "hello world"
run "$(read_in "$T/x.png")" FAKE_NOTEXT=1 FAKE_RAW='{"results":[{"file":"x","text":"read as plain text"}]}'
want_deny "a text-shaped result after dropping --no-text-files denies" "read as text by an older binary"
run "$(read_in "$T/x.png")" FAKE_EXIT=2 FAKE_STDERR='cheapshot: unknown option --pages'
want_deny "any other refusal is a failure" "exit 2"

# ---- Session id and budget env -----------------------------------------------------------------
fresh; png "$T/x.png"
run "$(read_in "$T/x.png" | jq -c '.conversationId = "-rf"')"
want_deny "dash-leading conversationId still reads" "hello world"
log_has "--session" && fail "dash-leading conversationId was passed: $(cat "$FAKE_LOG")" || pass "dash-leading conversationId is dropped"
fresh; png "$T/x.png"
run "$(read_in "$T/x.png")" CHEAPSHOT_READ_BUDGET=100 FAKE_ENV_LOG="$T/env.log"
if [ -s "$T/env.log" ] && ! grep -qv '^unset$' "$T/env.log"; then pass "CHEAPSHOT_READ_BUDGET never reaches the binary"
else fail "CHEAPSHOT_READ_BUDGET reached the binary: $(cat "$T/env.log")"; fi

# ---- FIFO ----------------------------------------------------------------------------------------
fresh
if mkfifo "$T/pipe.png" 2>/dev/null; then
  t0=$(date +%s)
  run "$(read_in "$T/pipe.png")"
  t1=$(date +%s)
  want_deny "a FIFO with an image name is denied, never opened" "not a regular file"
  [ $((t1 - t0)) -lt 5 ] && pass "FIFO: no hang" || fail "FIFO: took $((t1 - t0))s"
fi

# ---- Static checks on the hook -------------------------------------------------------------------
code_lines=$(grep -v '^[[:space:]]*#' "$hook")
# The six decisions in the web hooks doc (tests/SOURCE.md): only a plain deny is ever printed.
# deny_unless_prior_grant is a weaker deny (an earlier grant lets the read through), so it is
# banned with the rest.
if printf '%s\n' "$code_lines" | grep -Eq '(decision\\?"?[[:space:]]*:[[:space:]]*\\?"(allow|ask|force_ask))|auto_approve|deny_unless_prior_grant|hookSpecificOutput|permissionOverrides|"overwrite"'; then
  fail "hook code has an allow, ask, auto_approve, deny_unless_prior_grant, overwrite or permission string"
else pass "hook code emits no allow, ask, auto_approve, deny_unless_prior_grant, overwrite or permission keys"; fi

if printf '%s\n' "$code_lines" | grep -Eq "printf[[:space:]]+'\\{\\}|echo[[:space:]]+'?\\{\\}"; then
  fail "hook code prints {} (agy reads it as an empty decision and denies)"
else pass "hook code never prints {}"; fi
if printf '%s\n' "$code_lines" | grep -Fq -e 'cheapshot allow' -e 'cheapshot mask'; then
  fail "hook code names cheapshot allow or mask"
else pass "hook code names no cheapshot allow or mask"; fi
if printf '%s\n' "$code_lines" | grep -F CHEAPSHOT_PASSTHROUGH | grep -vq '^unset '; then
  fail "hook code reads CHEAPSHOT_PASSTHROUGH"
else pass "hook code only unsets CHEAPSHOT_PASSTHROUGH"; fi

# ---- The matcher ---------------------------------------------------------------------------------
# hooks.json's PreToolUse matcher is a regex on the tool name. Against the tool names the web hooks
# doc lists, it fires on read_file only; view_file is kept (tests/SOURCE.md, "Not in the shipped
# docs"). jq's regex is not agy's, but this pattern uses only anchors and an alternation.
matcher=$(jq -r '.cheapshot.PreToolUse[0].matcher' "$here/../hooks.json")
m_hit() { jq -n -e --arg m "$matcher" --arg t "$1" '$t | test($m)' >/dev/null 2>&1; }
for t in read_file view_file; do
  m_hit "$t" && pass "matcher fires on $t" || fail "matcher misses $t ($matcher)"
done
for t in write_file edit_file search_web run_command manage_task schedule call_mcp_tool \
  list_resources read_resource invoke_subagent define_subagent send_message manage_subagents \
  ask_question generate_image mcp_ocr_cheapshot_ocr read_file_x xread_file view_files ''; do
  m_hit "$t" && fail "matcher fires on \"$t\" ($matcher)" || pass "matcher skips \"$t\""
done

echo "$count checks, $fails failure(s) (hook shell: $HOOK_SH)"
[ "$fails" = 0 ]
