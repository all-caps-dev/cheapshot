#!/bin/sh
# POSIX sh. Runs the Codex view_image hook with canned hook inputs against the fake binary that
# the Claude plugin's tests use (plugin/tests/fake-bin/cheapshot, by path, never forked). No
# Vision, no Codex. Every reply the hook prints goes through check_contract, which holds it to
# what Codex accepts (the vendored output schema plus the parser rules in schema/SOURCE.md).
# HOOK_SH picks the shell that runs the hook: HOOK_SH=dash sh codex-plugin/tests/test-hook.sh.
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
hook="$here/../hooks/cheapshot-view-image.sh"
fake="$repo/plugin/tests/fake-bin"
schema="$here/schema/pre-tool-use.command.output.schema.json"
command -v jq >/dev/null || { echo "jq is required"; exit 1; }
# The shell that runs the hook, as an absolute path: run_path swaps PATH for that one command.
HS=$(command -v "${HOOK_SH:-sh}") || { echo "no ${HOOK_SH:-sh} on PATH"; exit 1; }
[ -x "$fake/cheapshot" ] || { echo "missing fake binary at $fake/cheapshot"; exit 1; }
fails=0
# The hook reads CHEAPSHOT_BIN; one set in the caller's shell must not pick the binary here.
unset CHEAPSHOT_BIN
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
pass() { echo "ok  $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

# The contract every reply must meet, as a jq program over {o: <reply>, tmp: <TMPDIR>, top: [...],
# hso: [...]}. It prints "ok" or the first rule the reply breaks. top and hso are the key lists
# the vendored schema allows at the top level and inside hookSpecificOutput.
contract='
  .o as $o | .tmp as $tmp | .grants as $grants | .top as $top | .hso as $hso
  | if ($o | type) != "object" then "reply is not an object"
    elif (($o | keys) - $top) != [] then "top-level keys outside the schema: \(($o | keys) - $top)"
    elif ($o | has("continue")) then "continue is set (Codex rejects continue:false; never send it)"
    elif ($o | has("stopReason")) then "stopReason is set"
    elif ($o | has("suppressOutput")) then "suppressOutput is set"
    elif ($o | has("decision")) then "legacy decision is set"
    elif ($o | has("reason")) then "legacy reason is set"
    elif ($o | has("systemMessage")) and (($o.systemMessage | type) != "string") then "systemMessage is not a string"
    elif ($o.hookSpecificOutput | type) != "object" then "no hookSpecificOutput object"
    elif (($o.hookSpecificOutput | keys) - $hso) != [] then "hookSpecificOutput keys outside the schema"
    elif $o.hookSpecificOutput.hookEventName != "PreToolUse" then "hookEventName is not PreToolUse"
    elif ($o.hookSpecificOutput | has("additionalContext")) then "additionalContext is set"
    elif $o.hookSpecificOutput.permissionDecision == "deny" then
      if ($o.hookSpecificOutput | has("updatedInput")) then "deny carries updatedInput"
      elif ($o.hookSpecificOutput.permissionDecisionReason | type) != "string" then "deny without a string reason"
      elif ($o.hookSpecificOutput.permissionDecisionReason | gsub("^\\s+|\\s+$"; "")) == "" then "deny with a blank reason"
      else "ok" end
    elif $o.hookSpecificOutput.permissionDecision == "allow" then
      ($o.hookSpecificOutput.updatedInput) as $u
      | if ($u | type) != "object" then "allow without an object updatedInput"
        elif (($u | keys) - ["path", "detail", "environment_id"]) != [] then "updatedInput keys beyond path, detail, environment_id"
        elif ($u.path | type) != "string" then "updatedInput.path is not a string"
        elif ($u.path | startswith($grants + "/view.")) | not then "updatedInput.path is not a fresh copy in the grants folder: \($u.path)"
        elif ($u.path | contains("/../")) then "updatedInput.path climbs out"
        else "ok" end
    else "permissionDecision is \($o.hookSpecificOutput.permissionDecision | tojson), not deny or allow" end'
top_keys=$(jq -c '.properties | keys' "$schema")
hso_keys=$(jq -c '.definitions.PreToolUseHookSpecificOutputWire.properties | keys' "$schema")
[ "$top_keys" = '["continue","decision","hookSpecificOutput","reason","stopReason","suppressOutput","systemMessage"]' ] \
  && pass "vendored schema has the expected top-level keys" || fail "vendored schema top-level keys changed: $top_keys"

fresh() {
  # New TMPDIR per case so the allowlist never leaks between cases.
  T=$(mktemp -d "$ROOT/case.XXXXXX")
  export TMPDIR="$T"
  export CHEAPSHOT_HOME="$T/home"
  G="$CHEAPSHOT_HOME/grants"
  mkdir -m 700 "$CHEAPSHOT_HOME" "$G" || exit 1
  export FAKE_LOG="$T/argv.log"
  : > "$FAKE_LOG"
}
# $1 path, $2 optional extra tool_input JSON fields (",\"detail\":\"high\""), $3 optional extra
# top-level fields. The shape Codex sends (pre-tool-use.command.input.schema.json).
input() {
  printf '{"session_id":"s1","transcript_path":null,"cwd":"/tmp","hook_event_name":"PreToolUse","model":"gpt-test","permission_mode":"default","turn_id":"t1","tool_use_id":"u1","tool_name":"view_image","tool_input":{"path":%s%s}%s}' \
    "$(jq -rn --arg p "$1" '$p | tojson')" "${2:-}" "${3:-}"
}
# Runs the hook on $TMPDIR/in with the fake binary first on PATH; sets $o, $e, $code. Arguments
# are NAME=value settings for the fake binary, passed through env(1) so none of them outlive the
# case (a pipeline into a function would run it in a subshell and lose $o).
# Both seal a hand-written allow file first, as cheapshot would; NO_SEAL=1 leaves it as written.
seal_dir="$repo/plugin/tests"; . "$seal_dir/seal.sh"
run() {
  [ "${NO_SEAL:-0}" = 1 ] || seal "$G/allow"
  e_f="$TMPDIR/stderr"
  o=$(env "$@" PATH="$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>"$e_f"); code=$?
  e=$(cat "$e_f")
}
# Same with a caller-chosen PATH ($1) and no fake binary.
run_path() {
  [ "${NO_SEAL:-0}" = 1 ] || seal "$G/allow"
  e_f="$TMPDIR/stderr"
  o=$(env PATH="$1" "$HS" "$hook" <"$TMPDIR/in" 2>"$e_f"); code=$?
  e=$(cat "$e_f")
}
# Every reply: exit 0, non-empty stdout, exactly one JSON value, and the contract above.
check_contract() {
  if [ "$code" != 0 ]; then fail "$1: exit $code (want 0)"; return; fi
  if [ -z "$o" ]; then fail "$1: empty stdout (Codex would run view_image unread)"; return; fi
  n=$(printf '%s' "$o" | jq -s 'length' 2>/dev/null) || n=bad
  if [ "$n" != 1 ]; then fail "$1: stdout is not exactly one JSON value: $o"; return; fi
  # The reply goes by stdin: a long one passed with --argjson would hit Linux's 128 KiB cap.
  contract_verdict=$(printf '%s' "$o" | jq -c --arg tmp "$TMPDIR" --arg grants "${CHEAPSHOT_HOME:-}/grants" --argjson top "$top_keys" --argjson hso "$hso_keys" \
        '{o: ., tmp: $tmp, grants: $grants, top: $top, hso: $hso}' | jq -r "$contract" 2>&1)
  [ "$contract_verdict" = ok ] && pass "$1: reply meets the Codex contract" || fail "$1: contract: $contract_verdict :: $o"
}
dec() { printf '%s' "$o" | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
reason() { printf '%s' "$o" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty'; }
msg() { printf '%s' "$o" | jq -r '.systemMessage // empty'; }
denied() { [ "$(dec)" = deny ] && pass "$1 is denied" || fail "$1 is denied: $o"; }
# The model's reason never names a fix, a bypass, or a shell run of cheapshot.
clean_reason() {
  case "$(reason)" in
    *"cheapturn allow"*|*"cheapturn mask"*|*"brew "*|*"CHEAPSHOT_PASSTHROUGH"*|*"in Bash"*|*"run cheapturn"*|*"terminal"*)
      fail "$1: model reason names a fix or bypass: $(reason)" ;;
    *) pass "$1: model reason names no fix or bypass" ;;
  esac
}
has_msg() { case "$(msg)" in *"$2"*) pass "$1: user message has '$2'" ;; *) fail "$1: user message lacks '$2': $(msg)" ;; esac; }
has_reason() { case "$(reason)" in *"$2"*) pass "$1: model reason has '$2'" ;; *) fail "$1: model reason lacks '$2': $(reason)" ;; esac; }
not_called() { [ ! -s "$FAKE_LOG" ] && pass "$1: binary not called" || fail "$1: binary was called: $(cat "$FAKE_LOG")"; }
# A failed read: denied, contract, clean reason, user told $2.
fail_closed() { check_contract "$1"; denied "$1"; clean_reason "$1"; has_msg "$1" "$2"; }
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# A PATH with jq and the basic tools but no cheapshot, whatever this machine has installed.
nobin=$(mktemp -d "$ROOT/nobin.XXXXXX"); ln -s "$(command -v jq)" "$nobin/jq"
NOBIN_PATH="$nobin:/usr/bin:/bin"
# A PATH with no jq: only the two tools the hook needs before its jq check.
nojq=$(mktemp -d "$ROOT/nojq.XXXXXX")
ln -s "$(command -v cat)" "$nojq/cat"; ln -s "$(command -v date)" "$nojq/date"

# 1. A png: denied, the reason is the redacted text plus the savings line.
fresh
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "png"; denied "png"; clean_reason "png"
case "$(reason)" in "hello world${nl:-
}key [AWS_KEY]"*) pass "png: reason starts with the redacted text" ;; *) fail "png: reason text: $(reason)" ;; esac
line="cheapturn: 1018 image tokens -> 37 text tokens. If you need the pixels for layout, ask the user to approve it."
case "$(reason)" in *"$line") pass "png: reason ends with the savings line" ;; *) fail "png: savings line: $(reason)" ;; esac
has_msg "png" "cheapturn: Done: read as text. 1018 image tokens -> 37 text tokens. To show the agent the pixels, run in a terminal: cheapturn allow '/tmp/shot.png'"
has_msg "png" "cheapturn mask '/tmp/shot.png'"
case "$e" in *"cheapturn allow '/tmp/shot.png'"*) pass "png: user line on stderr" ;; *) fail "png: user line on stderr: $e" ;; esac
grep -qx -- '--via read_hook --all-rules --session s1 --no-text-files --json --stats /tmp/shot.png' "$FAKE_LOG" \
  && pass "png: binary called with --via read_hook --all-rules --session --json --stats" || fail "png argv: $(cat "$FAKE_LOG")"
grep -q -- '--note-passthrough' "$FAKE_LOG" && fail "png: a deny is not recorded as a pass" || pass "png: no pass-through recorded"

# 2. Every image name ImageIO decodes is read; upper case too.
for x in jpg jpeg jpe webp gif heic heif heics hif avif jxl jp2 j2k jpf jpx j2c heifs avci mpo tif tiff bmp ico icns psd tga exr pbm pgm ppm hdr sgi pict qtif dib dds ktx ktx2 astc atx pvr dcm dicom pfm pct pic dng cr2 cr3 crw nef nrw arw orf ori rw2 raf pef srw sr2 srf 3fr erf mrw dcr mos iiq rwl fff dxo nefx axr raw PNG JPG; do
  fresh
  input "/tmp/shot.$x" > "$TMPDIR/in"; run
  v=$(jq -rn --argjson o "$o" --arg tmp "$TMPDIR" --arg grants "${CHEAPSHOT_HOME:-}/grants" --argjson top "$top_keys" --argjson hso "$hso_keys" '{o: $o, tmp: $tmp, grants: $grants, top: $top, hso: $hso}' 2>/dev/null | jq -r "$contract" 2>/dev/null)
  case "$code:$v:$(dec):$(reason)" in "0:ok:deny:hello world"*) ;; *) fail ".$x is read and denied with its text: $o" ;; esac
done
pass "every image extension is read and denied with its text (contract checked)"

# 3. A name with no extension is read too: view_image decodes bytes, not names.
fresh
input /tmp/blob > "$TMPDIR/in"; run
check_contract "no extension"; denied "no extension"; has_reason "no extension" "hello world"
grep -q -- '--json --stats /tmp/blob$' "$FAKE_LOG" && pass "no extension: binary read it" || fail "no extension argv: $(cat "$FAKE_LOG")"
has_msg "no extension" "This file has no extension"
# A dotfile has no extension either.
fresh
input /tmp/.avatar > "$TMPDIR/in"; run
check_contract "dotfile"; has_reason "dotfile" "hello world"

# 4. A .pdf: denied without a read, pointed at the MCP tool.
fresh
input /tmp/report.pdf > "$TMPDIR/in"; run
check_contract "pdf"; denied "pdf"; has_reason "pdf" "cheapshot_ocr"; not_called "pdf"; clean_reason "pdf"

# 5. Any other name is denied without a read: no silent pass (view_image would decode a
# .txt-named PNG as pixels).
for x in txt svg swift json md TXT; do
  fresh
  input "/tmp/shot.$x" > "$TMPDIR/in"; run
  check_contract ".$x"; denied ".$x"; not_called ".$x"
done

# 6. Input shapes that are not a local view_image call.
fresh
printf '{"session_id":"s1","cwd":"/tmp","tool_name":"view_image","tool_input":{"file_path":"/tmp/shot.png"}}' > "$TMPDIR/in"; run
check_contract "Claude-shaped file_path"; denied "Claude-shaped file_path"; not_called "Claude-shaped file_path"
fresh
printf '{"session_id":"s1","cwd":"/tmp","tool_name":"view_image","tool_input":{"path":42}}' > "$TMPDIR/in"; run
check_contract "numeric path"; denied "numeric path"; not_called "numeric path"
fresh
printf '{"session_id":"s1","cwd":"/tmp","tool_name":"view_image","tool_input":{"path":""}}' > "$TMPDIR/in"; run
check_contract "empty path"; denied "empty path"; not_called "empty path"
fresh
printf '{"session_id":"s1","cwd":"/tmp","tool_name":"view_image","tool_input":"shot.png"}' > "$TMPDIR/in"; run
check_contract "string tool_input"; denied "string tool_input"; not_called "string tool_input"
fresh
printf '{"session_id":"s1","cwd":"/tmp","tool_name":"Read","tool_input":{"path":"/tmp/shot.png"}}' > "$TMPDIR/in"; run
check_contract "another tool"; denied "another tool"; not_called "another tool"
fresh
input "$(printf '/tmp/a\nb.png')" > "$TMPDIR/in"; run
check_contract "newline in path"; denied "newline in path"; not_called "newline in path"
fresh
input /tmp/shot.png ',"environment_id":"remote-1"' > "$TMPDIR/in"; run
check_contract "environment_id"; denied "environment_id"; not_called "environment_id"; has_reason "environment_id" "environment_id"
fresh
input /tmp/shot.png ',"environment_id":null' > "$TMPDIR/in"; run
check_contract "environment_id null"; has_reason "environment_id null" "hello world"
fresh
input /tmp/shot.png '' ',"tool_target_is_remote":true' > "$TMPDIR/in"; run
check_contract "remote target"; denied "remote target"; not_called "remote target"
fresh
input /tmp/shot.png '' ',"tool_target_is_remote":false' > "$TMPDIR/in"; run
check_contract "local target"; has_reason "local target" "hello world"
fresh
input /tmp/shot.png ',"detail":"original"' > "$TMPDIR/in"; run
check_contract "detail original"; has_reason "detail original" "hello world"

# 7. Broken input and a broken install, all fixed denies.
fresh
printf '{"session_id":"s1","tool_name":"view_image","tool_input":{"path":"/tmp/sh' > "$TMPDIR/in"; run
check_contract "truncated JSON"; denied "truncated JSON"; not_called "truncated JSON"
fresh
printf '' > "$TMPDIR/in"; run
check_contract "empty stdin"; denied "empty stdin"; not_called "empty stdin"
fresh
printf 'not json at all' > "$TMPDIR/in"; run
check_contract "non-JSON stdin"; denied "non-JSON stdin"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run_path "$nojq"
fail_closed "missing jq" "brew install jq"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run_path "$NOBIN_PATH"
fail_closed "missing binary" "brew install all-caps-dev/tap/cheapturn"

# 8. A relative path resolves against .cwd, as view_image resolves it.
fresh
printf '{"session_id":"s1","cwd":"/work/dir","tool_name":"view_image","tool_input":{"path":"shots/a.png"}}' > "$TMPDIR/in"; run
check_contract "relative path"; grep -q -- '--json --stats /work/dir/shots/a.png$' "$FAKE_LOG" && pass "relative path: read against .cwd" || fail "relative path argv: $(cat "$FAKE_LOG")"
has_msg "relative path" "cheapturn allow '/work/dir/shots/a.png'"

# 9. A dash path: "--" before the absolute path, and the user's commands spell it absolute.
fresh
printf '{"session_id":"s1","cwd":"/work","tool_name":"view_image","tool_input":{"path":"-dash.png"}}' > "$TMPDIR/in"; run
check_contract "dash path"; has_reason "dash path" "hello world"
grep -qx -- '--via read_hook --all-rules --session s1 --no-text-files --json --stats -- /work/-dash.png' "$FAKE_LOG" && pass "dash path: -- before the path" || fail "dash path argv: $(cat "$FAKE_LOG")"
has_msg "dash path" "cheapturn allow '/work/-dash.png'"
fresh
printf '{"session_id":"s1","cwd":"/work","tool_name":"view_image","tool_input":{"path":"-dash.png"}}' > "$TMPDIR/in"; run FAKE_EXIT=2 FAKE_STDERR='cheapshot: unknown option --'
fail_closed "dash path, binary without --" "brew upgrade all-caps-dev/tap/cheapturn"

# 10. A failing binary: error, garbage, empty, wrong shape. All denied, user told how to fix it.
fresh
fakekey="AKIA""ABCDEFGHIJKLMNOP" # split so secret scanners skip the fixture, as in plugin/tests/test-hook.sh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR="cheapshot: boom $fakekey"
fail_closed "binary error" "brew reinstall all-caps-dev/tap/cheapturn"
has_msg "binary error" "Its error: cheapshot: boom [AWS_KEY]."
case "$(msg)" in *"$fakekey"*) fail "binary error: the error line was shown unredacted" ;; *) pass "binary error: the error line is redacted" ;; esac
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR='cheapshot: boom' FAKE_TEXT_EXIT=1
fail_closed "binary error, redaction run fails" "could not be redacted"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW='{"version":"0.7.4","redacted":false,"redaction_switch":"off","results":[{"file":"/tmp/shot.png","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"image_tokens":1018,"text_tokens":9,"lines":[{"n":1,"text":"k","bbox":[0,0,1,1],"confidence":1}]}],"image_tokens":1018,"text_tokens":9}'
case "$(printf '%s' "$o" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty')" in "key plain-value"*"Redaction is OFF (cheapturn redaction off), so this text is not redacted"*) pass "redaction off: the model is told" ;; *) fail "redaction off, model line: $o" ;; esac
case "$(msg)" in *"Redaction is OFF, nothing was hidden"*) pass "redaction off: the user is told" ;; *) fail "redaction off, user line: $o" ;; esac
# The reply must say redacted: true, or name the switch. Not redacted without it, or the two
# contradicting each other, is denied with none of the text.
for raw in '{"version":"0.7.4","redacted":false,"results":[{"file":"/tmp/shot.png","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"image_tokens":1018,"text_tokens":9,"lines":[]}],"image_tokens":1018,"text_tokens":9}' '{"version":"0.7.4","redacted":true,"redaction_switch":"off","results":[{"file":"/tmp/shot.png","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"image_tokens":1018,"text_tokens":9,"lines":[]}],"image_tokens":1018,"text_tokens":9}'; do
  fresh
  input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW="$raw"
  fail_closed "redaction not confirmed" "did not say it was redacted"
  case "$o" in *plain-value*) fail "redaction not confirmed: the text got through: $o" ;; *) pass "redaction not confirmed: no text in the reply" ;; esac
done
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW='{"version":"0.7.4","redacted":true,"results":[{"file":"/tmp/shot.png","text":"key plain-value","redactions":{},"ocr_status":"ok","retried":false,"image_tokens":1018,"text_tokens":9,"lines":[]}],"image_tokens":1018,"text_tokens":9}'
case "$o" in *"redaction off"*|*"Redaction is OFF"*) fail "redaction on: called off: $o" ;; *plain-value*) pass "redaction on: the text goes on as redacted" ;; *) fail "redaction on: $o" ;; esac
# An empty read is denied as before, and the user still hears that redaction is off.
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW='{"version":"0.7.4","redacted":false,"redaction_switch":"off","results":[{"file":"/tmp/shot.png","text":"","redactions":{},"ocr_status":"empty","retried":true,"lines":[]}],"image_tokens":1018,"text_tokens":0}'
case "$(msg)" in *"Redaction is OFF."*) pass "redaction off, empty read: the user is told" ;; *) fail "redaction off, empty read: $o" ;; esac
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW='not json'
fail_closed "garbage output" "unreadable output"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW=''
fail_closed "empty output" "unreadable output"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW='{"results":{}}'
fail_closed "results not an array" "unreadable output"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_RAW='[1,2]'
fail_closed "output not an object" "unreadable output"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_PARTIAL=1
fail_closed "partial failure" "brew reinstall"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR='cheapshot: cannot read rules file /x/rules.json'
fail_closed "broken rules file" "CHEAPSHOT_RULES"
# The binary's error for a bad rule can quote the pattern, which may be a private literal: it
# reaches neither the user message nor stderr.
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR='cheapshot: rule "acct" has an invalid pattern: MARKER-PRIV-7731'
fail_closed "bad rule pattern" "CHEAPSHOT_RULES"
case "$(msg)$e" in *MARKER-PRIV-7731*) fail "bad rule pattern: the pattern was shown" ;; *) pass "bad rule pattern: the pattern is in neither output" ;; esac
fresh
input /tmp/cheapshot-test-none.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR='cheapshot: no such file /tmp/cheapshot-test-none.png'
check_contract "missing file"; denied "missing file"; has_reason "missing file" "does not exist"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR='cheapshot: /tmp/shot.png: vision: the image is 20000 px tall, over the 40-band limit (12992 px), so it was not read'
fail_closed "band limit" "too tall to read"
fresh
printf 'x' > "$TMPDIR/blob"
input "$TMPDIR/blob" > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR="cheapshot: cannot read $TMPDIR/blob"
fail_closed "extensionless file that will not decode" "will not decode as an image"

# 11. Out of time: the binary's own limit, and the hook's budget (a hang). Never a pass.
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR='cheapshot: /tmp/shot.png: vision: no answer after 25 s, so the read was stopped'
fail_closed "binary timeout" "Run it again to retry"
has_msg "binary timeout" "cheapturn's own time limit"
# A path that merely carries the words does not count as a timeout.
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EXIT=1 FAKE_STDERR='cheapshot: /tmp/other.png: vision: no answer after 25 s, so the read was stopped'
fail_closed "timeout line for another path" "brew reinstall"
fresh
s0=$(date +%s)
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_SLEEP=6 FAKE_PIDS="$TMPDIR/pids" CHEAPSHOT_TEST_HOOK_BUDGET=1
s1=$(date +%s)
fail_closed "hang" "the hook's 1 s limit"
[ $((s1 - s0)) -lt 6 ] && pass "hang: stopped before the binary finished ($((s1 - s0)) s)" || fail "hang: took $((s1 - s0)) s"
grep -q 'done' "$TMPDIR/pids" 2>/dev/null && fail "hang: the binary's child ran to the end" || pass "hang: the binary and its child were stopped"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_SLEEP=6 FAKE_TERM_EXIT0=1 CHEAPSHOT_TEST_HOOK_BUDGET=1
fail_closed "hang, binary exits 0 on SIGTERM" "limit"
# The test budget only shrinks: 90 is the ceiling, and junk is ignored.
grep -qx 'budget=90' "$hook" && pass "budget is 90 s" || fail "budget line changed"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_ENV_LOG="$TMPDIR/env" CHEAPSHOT_READ_BUDGET=600
grep -qvx unset "$TMPDIR/env" && fail "CHEAPSHOT_READ_BUDGET reached the binary: $(cat "$TMPDIR/env")" || pass "CHEAPSHOT_READ_BUDGET never reaches the binary"

# 12. Older binaries: unknown flags are dropped one at a time; the read still works.
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_OLD=1 FAKE_NOSESSION=1 FAKE_NOVIA=1 FAKE_NOTEXT=1
check_contract "old binary"; has_reason "old binary" "could not verify an image-only read"; has_reason "old binary" "update cheapturn"
has_msg "old binary" "$fake/cheapshot (version 0.6.1)"
tail -n 1 "$FAKE_LOG" | grep -qx -- '--json --stats /tmp/shot.png' && pass "old binary: every unknown flag dropped" || fail "old binary argv: $(cat "$FAKE_LOG")"
fresh
printf '{"session_id":"-h","cwd":"/tmp","tool_name":"view_image","tool_input":{"path":"/tmp/shot.png"}}' > "$TMPDIR/in"; run
check_contract "dash session id"; grep -q -- '--session' "$FAKE_LOG" && fail "a dash session id is passed" || pass "a dash session id is not passed"
fresh
printf '{"cwd":"/tmp","tool_name":"view_image","tool_input":{"path":"/tmp/shot.png"}}' > "$TMPDIR/in"; run
check_contract "no session id"; grep -q -- '--session' "$FAKE_LOG" && fail "no session id still passes --session" || pass "no session id: no --session"

# 12b. Which binary runs. A stale cheapshot ahead of the good one on PATH (a hand-built 0.5.0-dev
# in ~/bin, ahead of Homebrew in an app's PATH) is skipped; CHEAPSHOT_BIN names the binary outright.
stale=$(mktemp -d "$ROOT/stale.XXXXXX")
cat > "$stale/cheapshot" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG.stale"
[ "$1" = --version ] && { echo 0.5.0-dev; exit 0; }
echo '{"version":"0.5.0-dev","results":[{"file":"/tmp/shot.png","text":"stale-marker","image_tokens":9,"text_tokens":1}]}'
STUB
chmod +x "$stale/cheapshot"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run_path "$stale:$fake:$PATH"
check_contract "stale first on PATH"; has_reason "stale first on PATH" "hello world"
[ "$(cat "$FAKE_LOG.stale" 2>/dev/null)" = --version ] && pass "stale binary: only asked its version" || fail "stale binary ran: $(cat "$FAKE_LOG.stale" 2>/dev/null)"
fresh
input /tmp/shot.png > "$TMPDIR/in"; run_path "$stale:$NOBIN_PATH"
check_contract "only a stale binary"; denied "only a stale binary"
has_reason "only a stale binary" "update cheapturn"; has_msg "only a stale binary" "$stale/cheapshot is version 0.5.0-dev"
has_msg "only a stale binary" "needs 0.6.0 or later"
case "$o" in *stale-marker*) fail "only a stale binary: its read was used" ;; *) pass "only a stale binary: never read" ;; esac
fresh
input /tmp/shot.png > "$TMPDIR/in"; o=$(env CHEAPSHOT_BIN="$fake/cheapshot" PATH="$stale:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>"$TMPDIR/stderr"); code=$?
check_contract "CHEAPSHOT_BIN"; has_reason "CHEAPSHOT_BIN" "hello world"
[ ! -s "$FAKE_LOG.stale" ] && pass "CHEAPSHOT_BIN: PATH not searched" || fail "CHEAPSHOT_BIN: stale binary asked"
fresh
input /tmp/shot.png > "$TMPDIR/in"; o=$(env CHEAPSHOT_BIN="$stale/cheapshot" PATH="$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>"$TMPDIR/stderr"); code=$?
check_contract "stale CHEAPSHOT_BIN"; denied "stale CHEAPSHOT_BIN"; has_reason "stale CHEAPSHOT_BIN" "update cheapturn"; not_called "stale CHEAPSHOT_BIN"
for bad in cheapturn "$ROOT/nothing-here" "$stale"; do
  fresh
  input /tmp/shot.png > "$TMPDIR/in"; o=$(env CHEAPSHOT_BIN="$bad" PATH="$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>"$TMPDIR/stderr"); code=$?
  check_contract "CHEAPSHOT_BIN=$bad"; denied "CHEAPSHOT_BIN=$bad"; has_msg "CHEAPSHOT_BIN=$bad" "not an absolute path to an executable file"; not_called "CHEAPSHOT_BIN=$bad"
done
# A PATH entry that is not absolute is never searched, so nothing runs from the working folder.
fresh
input /tmp/shot.png > "$TMPDIR/in"; o=$(cd "$fake" && env PATH=".:$NOBIN_PATH" "$HS" "$hook" <"$TMPDIR/in" 2>"$TMPDIR/stderr"); code=$?
check_contract "relative PATH entry"; has_reason "relative PATH entry" "not installed"; not_called "relative PATH entry"

# A program older than 0.8.0 has only the name cheapshot: the commands for a person must exist there.
fresh
mkdir "$T/oldbin"; ln -s "$fake/cheapshot" "$T/oldbin/cheapshot"
input /tmp/shot.png > "$TMPDIR/in"; run_path "$T/oldbin:$NOBIN_PATH"
check_contract "old program only"
has_msg "old program only" "cheapshot allow '/tmp/shot.png'"
has_msg "old program only" "cheapshot mask '/tmp/shot.png'"

# 13. OCR status. Empty text always denies (a photo too: no pass in Codex); flagged text goes through.
fresh
input /tmp/shot.png > "$TMPDIR/in"; run FAKE_EMPTY_TEXT=1
fail_closed "empty text, legacy binary" "cheapturn allow '/tmp/shot.png'"
photo='{"version":"0.7.0","results":[{"file":"/tmp/p.jpg","text":"","ocr_status":"empty","retried":false,"screenshot_like":false,"image_tokens":900,"text_tokens":0}],"image_tokens":900,"text_tokens":0}'
fresh
input /tmp/p.jpg > "$TMPDIR/in"; run FAKE_RAW="$photo"
fail_closed "blank photo" "cheapturn allow '/tmp/p.jpg'"
has_msg "blank photo" "cheapturn mask '/tmp/p.jpg'"
grep -q -- '--note-passthrough' "$FAKE_LOG" && fail "blank photo: recorded as a pass" || pass "blank photo: not a pass"
retried='{"version":"0.7.0","results":[{"file":"/tmp/s.png","text":"","ocr_status":"empty","retried":true,"image_tokens":900,"text_tokens":0}],"image_tokens":900,"text_tokens":0}'
fresh
input /tmp/s.png > "$TMPDIR/in"; run FAKE_RAW="$retried"
fail_closed "blank after retry" "even after a retry"
oldv='{"version":"0.6.0","results":[{"file":"/tmp/s.png","text":"","ocr_status":"empty","retried":true,"image_tokens":900,"text_tokens":0}],"image_tokens":900,"text_tokens":0}'
fresh
input /tmp/s.png > "$TMPDIR/in"; run FAKE_RAW="$oldv"
fail_closed "blank on a 0.6.0 binary" "first update cheapturn"
case "$(msg)" in *"cheapturn mask"*) fail "0.6.0 binary: mask named" ;; *) pass "0.6.0 binary: mask not named" ;; esac
flagged='{"version":"0.7.0","results":[{"file":"/tmp/s.png","text":"partial line","ocr_status":"ok","retried":true,"image_tokens":900,"text_tokens":3}],"image_tokens":900,"text_tokens":3}'
fresh
input /tmp/s.png > "$TMPDIR/in"; run FAKE_RAW="$flagged"
check_contract "retried read"; has_reason "retried read" "partial line"; has_reason "retried read" "some lines may be missing"
has_msg "retried read" "Read as text, with gaps"
pdfshape='{"version":"0.7.0","results":[{"file":"/tmp/s.png","text":"pdf-result-marker","source":{"pages":2},"image_tokens":9,"text_tokens":1}],"image_tokens":9,"text_tokens":1}'
fresh
input /tmp/s.png > "$TMPDIR/in"; run FAKE_RAW="$pdfshape"
check_contract "PDF-shaped result on an image name"; denied "PDF-shaped result on an image name"
case "$o" in *pdf-result-marker*) fail "PDF result text disclosed" ;; *) pass "PDF result text withheld" ;; esac

# 14. A long text arrives whole in the reason (no argument limit on the way).
fresh
big=$(awk 'BEGIN { for (i = 0; i < 6000; i++) printf "line %05d of a long screenshot text\\n", i }')
# The payload goes by file: one environment string over 128 KiB fails execve on Linux (E2BIG).
printf '{"version":"0.7.0","results":[{"file":"/tmp/s.png","text":"%send","ocr_status":"ok","retried":false,"image_tokens":9,"text_tokens":1}],"image_tokens":9,"text_tokens":1}\n' "$big" > "$TMPDIR/raw"
input /tmp/s.png > "$TMPDIR/in"; run FAKE_RAW_FILE="$TMPDIR/raw"
check_contract "long text"
case "$(reason)" in "line 00000"*"line 05999 of a long screenshot text${nl:-
}end${nl:-
}${nl:-
}cheapturn: 9 image tokens"*) pass "long text: the whole text arrives" ;; *) fail "long text: reason was cut ($(reason | wc -c) bytes)" ;; esac

# 15. The allowlist. Only hashed entries are honoured; a hit answers allow with updatedInput
# pointing at a fresh private copy.
now=$(date +%s)
# 15a0. A newer `cheapshot allow` (PR #327) keeps the stripped copy in <grants>/allowed: the hook
# serves it and deletes it once spent; a copy in a folder under that root, or a symlink, is left.
fresh
mkdir -m 700 "$G/allowed" "$G/allowed/sub"
printf 'stripped pixels' > "$G/allowed/shot.png"
printf 'keep' > "$G/allowed/sub/nested.png"
printf '%s\t%s\t%s\t%s\n' "$((now + 200))" /tmp/shot.png "$(sha "$G/allowed/shot.png")" "$G/allowed/shot.png" > "$G/allow"
input /tmp/shot.png > "$TMPDIR/in"; run
[ "$(dec)" = allow ] && pass "grants copy allow: allowed" || fail "grants copy allow: $o"
[ ! -e "$G/allowed/shot.png" ] && pass "grants copy allow: copy deleted" || fail "grants copy allow: copy left"
printf 'keep' > "$TMPDIR/target.png"; ln -s "$TMPDIR/target.png" "$G/allowed/link.png"
{ printf '%s\t%s\t%s\t%s\n' "$((now - 10))" /tmp/a.png "$(sha "$G/allowed/sub/nested.png")" "$G/allowed/sub/nested.png"
  printf '%s\t%s\t%s\t%s\n' "$((now - 10))" /tmp/b.png "$(sha "$TMPDIR/target.png")" "$G/allowed/link.png"
  printf '%s\t%s\t%s\t%s\n' "$((now - 10))" /tmp/c.png "$(sha "$TMPDIR/target.png")" "$G//allowed/./sub/../gone.png"; } > "$G/allow"
printf 'x' > "$G/allowed/gone.png"
input /tmp/shot.png > "$TMPDIR/in"; run
[ -f "$G/allowed/sub/nested.png" ] && pass "grants copy: nested file left" || fail "grants copy: nested file deleted"
[ -L "$G/allowed/link.png" ] && [ -f "$TMPDIR/target.png" ] && pass "grants copy: symlink and its target left" || fail "grants copy: symlink followed"
[ ! -e "$G/allowed/gone.png" ] && pass "grants copy: odd spelling of the root still matched" || fail "grants copy: odd spelling missed"
# 15a. An image allow (four fields: the stripped copy in cheapshot-allowed and its hash).
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'stripped pixels' > "$TMPDIR/cheapshot-allowed/shot.png"
printf '%s\t%s\t%s\t%s\n' "$((now + 200))" /tmp/shot.png "$(sha "$TMPDIR/cheapshot-allowed/shot.png")" "$TMPDIR/cheapshot-allowed/shot.png" > "$G/allow"
input /tmp/shot.png ',"detail":"original"' > "$TMPDIR/in"; run
check_contract "image allow"
[ "$(dec)" = allow ] && pass "image allow: allowed" || fail "image allow: $o"
cp_path=$(printf '%s' "$o" | jq -r '.hookSpecificOutput.updatedInput.path // empty')
case "$cp_path" in "$G"/view.*/shot.png) pass "image allow: path is a fresh copy" ;; *) fail "image allow: path $cp_path" ;; esac
[ -f "$cp_path" ] && [ "$(cat "$cp_path")" = "stripped pixels" ] && pass "image allow: the copy holds the stripped bytes" || fail "image allow: copy content"
[ "$(mode "$cp_path")" = 600 ] && [ "$(mode "$(dirname "$cp_path")")" = 700 ] && pass "image allow: copy 0600 in a 0700 folder" || fail "image allow: modes $(mode "$cp_path") $(mode "$(dirname "$cp_path")")"
[ "$(printf '%s' "$o" | jq -r '.hookSpecificOutput.updatedInput.detail')" = original ] && pass "image allow: detail kept" || fail "image allow: detail lost: $o"
[ ! -s "$G/allow" ] && pass "image allow: entry used up" || fail "image allow: entry left: $(cat "$G/allow")"
[ ! -e "$TMPDIR/cheapshot-allowed/shot.png" ] && pass "image allow: allow copy deleted" || fail "image allow: allow copy left"
grep -qx -- '--note-passthrough allow --session s1' "$FAKE_LOG" && pass "image allow: recorded" || fail "image allow: not recorded: $(cat "$FAKE_LOG")"
grep -q -- '--json' "$FAKE_LOG" && fail "image allow: OCR ran" || pass "image allow: no OCR run"
# Used once: the next call is read as text again.
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "image allow, second call"; has_reason "image allow, second call" "hello world"

# 15a2. A relative path with "." and ".." parts matches the entry `cheapshot allow` saved for the
# folded path (standardizingPath), so the allow command the hook prints works for it.
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'stripped pixels' > "$TMPDIR/cheapshot-allowed/shot.png"
printf '%s\t%s\t%s\t%s\n' "$((now + 200))" /tmp/shot.png "$(sha "$TMPDIR/cheapshot-allowed/shot.png")" "$TMPDIR/cheapshot-allowed/shot.png" > "$G/allow"
input ./x/../shot.png > "$TMPDIR/in"; run
check_contract "folded relative allow"
[ "$(dec)" = allow ] && pass "folded relative allow: allowed" || fail "folded relative allow: $o"
[ ! -s "$G/allow" ] && pass "folded relative allow: entry used up" || fail "folded relative allow: entry left: $(cat "$G/allow")"

# 15b. A mask entry (three fields: the masked copy and its hash), on a 0.6.1 binary.
fresh
printf 'masked pixels' > "$TMPDIR/masked.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/masked.png" "$(sha "$TMPDIR/masked.png")" > "$G/allow"
input "$TMPDIR/masked.png" > "$TMPDIR/in"; run
check_contract "mask entry"
[ "$(dec)" = allow ] && pass "mask entry: allowed" || fail "mask entry: $o"
case "$(printf '%s' "$o" | jq -r '.hookSpecificOutput.updatedInput.path')" in "$G"/view.*/masked.png) pass "mask entry: fresh copy" ;; *) fail "mask entry path: $o" ;; esac
[ -f "$TMPDIR/masked.png" ] && pass "mask entry: masked copy itself left alone" || fail "mask entry: masked copy deleted"

# 15c. A mask entry from a binary older than 0.6.1 is used up, never honoured.
for v in 0.6.0 0.6.1-dev garbage; do
  fresh
  printf 'masked pixels' > "$TMPDIR/masked.png"
  printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/masked.png" "$(sha "$TMPDIR/masked.png")" > "$G/allow"
  input "$TMPDIR/masked.png" > "$TMPDIR/in"; run FAKE_VERSION=$v
  check_contract "mask entry, binary $v"; denied "mask entry, binary $v"
  has_msg "mask entry, binary $v" "mask entry for this file was not honoured"
  [ ! -s "$G/allow" ] && pass "mask entry, binary $v: used up" || fail "mask entry, binary $v: left"
done

# 15d. A plain (hashless) entry is stale: used up, and the image is read as text.
fresh
printf '%s\t%s\n' "$((now + 200))" /tmp/shot.png > "$G/allow"
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "plain entry"; denied "plain entry"; has_reason "plain entry" "hello world"
has_msg "plain entry" "was not honoured"
[ ! -s "$G/allow" ] && pass "plain entry: used up" || fail "plain entry: left"

# 15e. A tampered copy (hash mismatch) is refused and used up.
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'tampered' > "$TMPDIR/cheapshot-allowed/shot.png"
printf '%s\t%s\t%s\t%s\n' "$((now + 200))" /tmp/shot.png "0000000000000000000000000000000000000000000000000000000000000000" "$TMPDIR/cheapshot-allowed/shot.png" > "$G/allow"
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "tampered copy"; denied "tampered copy"; has_reason "tampered copy" "hello world"
[ ! -s "$G/allow" ] && pass "tampered copy: used up" || fail "tampered copy: left"
ls -d "$TMPDIR"/cheapshot-read.* "$G"/view.* >/dev/null 2>&1 && fail "tampered copy: a fresh copy was left behind" || pass "tampered copy: no copy left"

# 15e2. The sweeps: old checked copies in the grants folder and old cheapshot-read.* folders in
# TMPDIR go; a young copy, a folder not made by mktemp -d (mode 755), and TMPDIR itself stay.
fresh
mkdir -m 700 "$G/view.old" "$G/view.young" "$TMPDIR/cheapshot-read.old"
mkdir -m 755 "$TMPDIR/cheapshot-read.loose"
touch -t 202001010000 "$G/view.old" "$TMPDIR/cheapshot-read.old" "$TMPDIR/cheapshot-read.loose"
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "sweeps"; denied "sweeps"
[ ! -e "$G/view.old" ] && [ ! -e "$TMPDIR/cheapshot-read.old" ] && pass "sweeps: old copies removed" || fail "sweeps: old copies left"
[ -d "$G/view.young" ] && pass "sweeps: a young copy stays" || fail "sweeps: young copy removed"
[ -d "$TMPDIR/cheapshot-read.loose" ] && pass "sweeps: a folder not made by mktemp -d stays" || fail "sweeps: mode-755 folder removed"
self="$T/cheapshot-read.self"; mkdir -m 700 "$self"; touch -t 202001010000 "$self"
input /tmp/shot.png > "$self/in"
o=$(env TMPDIR="$self" PATH="$fake:$PATH" "$HS" "$hook" <"$self/in" 2>/dev/null)
touch -t 202001010000 "$self"
o=$(env TMPDIR="$self" PATH="$fake:$PATH" "$HS" "$hook" <"$self/in" 2>/dev/null)
[ -d "$self" ] && [ -f "$self/in" ] && pass "sweeps: a TMPDIR named cheapshot-read.* is never removed" || fail "sweeps: TMPDIR itself removed"

# 15f. A symlinked copy is refused.
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'real' > "$TMPDIR/real.png"
ln -s "$TMPDIR/real.png" "$TMPDIR/cheapshot-allowed/shot.png"
printf '%s\t%s\t%s\t%s\n' "$((now + 200))" /tmp/shot.png "$(sha "$TMPDIR/real.png")" "$TMPDIR/cheapshot-allowed/shot.png" > "$G/allow"
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "symlinked copy"; denied "symlinked copy"

# 15g. An expired entry is dropped and not honoured; other live entries are kept.
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'old' > "$TMPDIR/cheapshot-allowed/shot.png"
{ printf '%s\t%s\t%s\t%s\n' "$((now - 10))" /tmp/shot.png "$(sha "$TMPDIR/cheapshot-allowed/shot.png")" "$TMPDIR/cheapshot-allowed/shot.png"
  printf '%s\t%s\t%s\n' "$((now + 200))" /tmp/other.png abc; } > "$G/allow"
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "expired entry"; denied "expired entry"
[ ! -e "$TMPDIR/cheapshot-allowed/shot.png" ] && pass "expired entry: copy deleted" || fail "expired entry: copy left"
grep -q '/tmp/other.png' "$G/allow" && ! grep -q '/tmp/shot.png' "$G/allow" \
  && pass "expired entry: dropped, live entry kept" || fail "expired entry: allow file $(cat "$G/allow")"

# 15g2. PR #319 Astra review: a last line with no trailing newline is a record whose write did
# not finish, so it is never honoured. With nothing else spent the file is not rewritten; when an
# expired entry makes the hook rewrite it, the cut-off line is left out and the live entry is kept.
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'stripped pixels' > "$TMPDIR/cheapshot-allowed/shot.png"
s1=$(sha "$TMPDIR/cheapshot-allowed/shot.png")
printf '%s\t/tmp/other.png\tabc\n%s\t/tmp/shot.png\t%s\t%s' "$((now + 200))" "$((now + 200))" "$s1" "$TMPDIR/cheapshot-allowed/shot.png" > "$G/allow"
cp "$G/allow" "$T/allow.before"
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "unterminated entry"; denied "unterminated entry"
grep -q -- '--note-passthrough allow' "$FAKE_LOG" && fail "unterminated entry: recorded as an allow" || pass "unterminated entry: not recorded as an allow"
[ -z "$(find "$G" -name 'view.*')" ] && pass "unterminated entry: no checked copy made" || fail "unterminated entry: checked copy made"
cmp -s "$G/allow" "$T/allow.before" && pass "unterminated entry: nothing spent, file not rewritten" || fail "unterminated entry: file changed: $(cat "$G/allow")"
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'stripped pixels' > "$TMPDIR/cheapshot-allowed/shot.png"
s1=$(sha "$TMPDIR/cheapshot-allowed/shot.png")
printf '%s\t/tmp/old.png\n%s\t/tmp/other.png\tabc\n%s\t/tmp/shot.png\t%s\t%s' "$((now - 10))" "$((now + 200))" "$((now + 200))" "$s1" "$TMPDIR/cheapshot-allowed/shot.png" > "$G/allow"
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "unterminated entry, rewrite"; denied "unterminated entry, rewrite"
grep -q -- '--note-passthrough allow' "$FAKE_LOG" && fail "unterminated entry, rewrite: recorded as an allow" || pass "unterminated entry, rewrite: not recorded as an allow"
[ "$(cat "$G/allow")" = "$((now + 200))	/tmp/other.png	abc" ] && pass "unterminated entry, rewrite: cut-off line dropped, live entry kept" || fail "unterminated entry, rewrite: allow file $(cat "$G/allow")"

# 15g3. PR #319 Astra review: an allow file the hook cannot open for reading (mode 000) is not
# rewritten from an empty read. Every entry stays, the call is read as text, and the lock and the
# rewrite's temp file are gone. Root reads a mode 000 file, so the case is skipped as root.
if [ "$(id -u)" = 0 ]; then
  echo "skip unreadable allow file (running as root, which reads a mode 000 file)"
else
  fresh
  mkdir -m 700 "$TMPDIR/cheapshot-allowed"
  printf 'stripped pixels' > "$TMPDIR/cheapshot-allowed/shot.png"
  { printf '%s\t%s\t%s\t%s\n' "$((now + 200))" /tmp/shot.png "$(sha "$TMPDIR/cheapshot-allowed/shot.png")" "$TMPDIR/cheapshot-allowed/shot.png"
    printf '%s\t/tmp/other.png\tabc\n' "$((now + 200))"; } > "$G/allow"
  cp "$G/allow" "$T/allow.before"
  chmod 000 "$G/allow"
  input /tmp/shot.png > "$TMPDIR/in"; run
  chmod 600 "$G/allow"
  check_contract "unreadable allow file"; denied "unreadable allow file"
  cmp -s "$G/allow" "$T/allow.before" && pass "unreadable allow file: every entry is kept" || fail "unreadable allow file: entries lost: $(cat "$G/allow")"
  [ ! -e "$G/allow.lock" ] && pass "unreadable allow file: lock released" || fail "unreadable allow file: lock left behind"
  [ -z "$(find "$G" -name 'allow.??????' -o -name 'view.*')" ] && pass "unreadable allow file: no temp file or copy left" || fail "unreadable allow file: left: $(ls "$G")"
fi

# 15g4. PR #319 Astra review: the rewrite's write fails (a file size limit, so it fails with EFBIG;
# SIGXFSZ is ignored so the shell sees the error instead of dying). A short rewrite is never moved
# over the allow file: it stays byte for byte, and the call is read as text. The kept entries total
# well over the 512-byte limit (`ulimit -f` counts 512-byte blocks in sh and dash), and one of them
# is longer than the limit on its own. The reply goes to a pipe, which the limit does not cover.
fresh
mkdir -m 700 "$TMPDIR/cheapshot-allowed"
printf 'stripped pixels' > "$TMPDIR/cheapshot-allowed/shot.png"
long=$(printf '%01500d' 0 | tr 0 a)
{ printf '%s\t%s\t%s\t%s\n' "$((now + 200))" /tmp/shot.png "$(sha "$TMPDIR/cheapshot-allowed/shot.png")" "$TMPDIR/cheapshot-allowed/shot.png"
  for i in 1 2 3 4 5 6 7 8; do printf '%s\t/tmp/kept-%s.png\tabc\n' "$((now + 200))" "$i"; done
  printf '%s\t/tmp/%s.png\tabc\n' "$((now + 200))" "$long"; } > "$G/allow"
cp "$G/allow" "$T/allow.before"; seal "$G/allow"
input /tmp/shot.png > "$TMPDIR/in"
o=$( (trap '' XFSZ; ulimit -f 1; env PATH="$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>/dev/null) ); code=$?
check_contract "short rewrite"; denied "short rewrite"
grep -q -- '--note-passthrough allow' "$FAKE_LOG" && fail "short rewrite: recorded as an allow" || pass "short rewrite: not recorded as an allow"
cmp -s "$G/allow" "$T/allow.before" && pass "short rewrite: the allow file is unchanged" || fail "short rewrite: the allow file changed ($(wc -c < "$G/allow") bytes, was $(wc -c < "$T/allow.before"))"
[ ! -e "$G/allow.lock" ] && pass "short rewrite: lock released" || fail "short rewrite: lock left behind"
[ -z "$(find "$G" -name 'allow.??????' -o -name 'view.*')" ] && pass "short rewrite: no temp file or copy left" || fail "short rewrite: left: $(ls "$G")"
[ -f "$TMPDIR/cheapshot-allowed/shot.png" ] && pass "short rewrite: allow copy kept for a retry" || fail "short rewrite: allow copy deleted"
# Control: the same file with no size limit is used, so the deny above is the failed write, and that
# run gave the entry back.
input /tmp/shot.png > "$TMPDIR/in"; run
check_contract "short rewrite control"
[ "$(dec)" = allow ] && pass "short rewrite control: with no limit the entry is used" || fail "short rewrite control: $o"
grep -q '/tmp/shot.png' "$G/allow" && fail "short rewrite control: entry consumed" || pass "short rewrite control: entry consumed"
[ "$(grep -c . "$G/allow")" = 9 ] && pass "short rewrite control: the nine other entries kept" || fail "short rewrite control: $(grep -c . "$G/allow") entries left"

# 15h. A relative path matches its absolute entry (resolved against .cwd).
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"
printf '{"session_id":"s1","cwd":"%s","tool_name":"view_image","tool_input":{"path":"m.png"}}' "$TMPDIR" > "$TMPDIR/in"; run
check_contract "relative path, absolute entry"
[ "$(dec)" = allow ] && pass "relative path, absolute entry: allowed" || fail "relative path, absolute entry: $o"

# 15i. An entry spelled with /private matches the path without it (macOS /tmp is /private/tmp).
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "/private$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"
input "$TMPDIR/m.png" > "$TMPDIR/in"; run
check_contract "/private entry"
[ "$(dec)" = allow ] && pass "/private entry: allowed" || fail "/private entry: $o"

# 15j. A call for another file leaves the allow file as it was (no rewrite to race with).
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"
before=$(ls -i "$G/allow")
input /tmp/other.png > "$TMPDIR/in"; run
check_contract "unrelated call"; denied "unrelated call"
[ "$(ls -i "$G/allow")" = "$before" ] && pass "unrelated call: allow file not rewritten" || fail "unrelated call: allow file rewritten"
[ ! -e "$G/allow.lock" ] && pass "unrelated call: lock released" || fail "unrelated call: lock left"

# 15k. While another hook holds the lock, the entry is not spent and the image is read as text.
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"
mkdir "$G/allow.lock"
: > "$G/allow.lock/owner"
input "$TMPDIR/m.png" > "$TMPDIR/in"
started=$(date +%s)
run
elapsed=$(( $(date +%s) - started ))
[ "$elapsed" -ge 5 ] && [ "$elapsed" -le 15 ] && pass "busy wait: $elapsed s" || fail "busy wait: $elapsed s"
has_msg "busy grant" "allow file was busy"
case "$(reason)" in *busy*) fail "busy note in model reason" ;; *) pass "busy note user-only" ;; esac
check_contract "lock held"; denied "lock held"
grep -q "$TMPDIR/m.png" "$G/allow" && pass "lock held: entry not spent" || fail "lock held: entry spent"
[ -d "$G/allow.lock" ] && pass "lock held: other hook's lock left alone" || fail "lock held: lock removed"

# 15k2. A lock older than 3 minutes (a killed hook) is cleared; a 2-minute-old one (a holder still
# in its 90 s version check plus the read) is not. touch -t takes local time, so TZ=UTC on both.
lock_aged() {
  then_s=$(( $(date +%s) - $1 ))
  ts=$(date -u -r "$then_s" +%Y%m%d%H%M.%S 2>/dev/null || date -u -d "@$then_s" +%Y%m%d%H%M.%S)
  mkdir "$G/allow.lock" && TZ=UTC touch -t "$ts" "$G/allow.lock/owner" "$G/allow.lock"
}
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"
lock_aged 120
input "$TMPDIR/m.png" > "$TMPDIR/in"; run
check_contract "2-minute lock"; denied "2-minute lock"
grep -q "$TMPDIR/m.png" "$G/allow" && pass "2-minute lock: entry not spent" || fail "2-minute lock: entry spent"
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"
lock_aged 240
input "$TMPDIR/m.png" > "$TMPDIR/in"; run
check_contract "4-minute lock"
[ "$(dec)" = allow ] && pass "4-minute lock: cleared, entry used" || fail "4-minute lock: $o"

# 15k3. One entry is answered once, whatever happens to the lock (the Read hook's 6d2). A hook is
# held just before its mv while its lock is made to look 3 minutes old, so a second hook clears the
# lock and reads the same entry.
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$(($(date +%s) + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"; seal "$G/allow"
cp "$G/allow" "$T/again"
mkdir "$T/slow"; printf '#!/bin/sh\nsleep 4\nexec "%s" "$@"\n' "$(command -v mv)" > "$T/slow/mv"; chmod +x "$T/slow/mv"
input "$TMPDIR/m.png" > "$TMPDIR/in"
( PATH="$T/slow:$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" > "$T/race1.out" 2>/dev/null ) &
i=0; until [ -n "$(find "$G" -name 'used.*')" ] || [ "$i" -ge 50 ]; do sleep 0.1; i=$((i + 1)); done
touch -t 202601010000 "$G/allow.lock/owner" "$G/allow.lock"
PATH="$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" > "$T/race2.out" 2>/dev/null
wait
n=0; for r in "$T/race1.out" "$T/race2.out"; do [ "$(jq -r '.hookSpecificOutput.permissionDecision' < "$r")" = allow ] && n=$((n + 1)); done
[ "$n" = 1 ] && pass "held hook loses its lock: the entry is still used once" || fail "held hook loses its lock: $n allows"
cp "$T/again" "$G/allow"
run; check_contract "entry put back"; denied "entry put back after use"
# The expiry is read again after the claim, so a hook held past it does not use the entry. This date
# is 20 s ahead from the claim until the lock is released, more than the entry has left and less
# than the hook's time budget.
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$(($(date +%s) + 15))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"; seal "$G/allow"
mkdir "$T/late"; printf '#!/bin/sh\nn=$("%s" "$@") || exit\n[ "$*" = +%%s ] && [ -d "%s/allow.lock" ] && [ -n "$(find "%s" -name "used.*")" ] && n=$((n + 20))\necho "$n"\n' "$(command -v date)" "$G" "$G" > "$T/late/date"; chmod +x "$T/late/date"
input "$TMPDIR/m.png" > "$TMPDIR/in"
o=$(PATH="$T/late:$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>/dev/null); denied "an entry that expired while the hook was held"
# A hook that ends with the entry still in the file gives its claim back, so the next call can use the
# entry: one stopped while it copies, and one whose copy and rewrite both fail.
for c in stopped failed; do
  fresh
  printf 'masked pixels' > "$TMPDIR/m.png"
  printf '%s\t%s\t%s\n' "$(($(date +%s) + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"; seal "$G/allow"
  input "$TMPDIR/m.png" > "$TMPDIR/in"
  if [ "$c" = stopped ]; then
    mkdir "$T/heldcp"; printf '#!/bin/sh\nsleep 2\nexec "%s" "$@"\n' "$(command -v cp)" > "$T/heldcp/cp"; chmod +x "$T/heldcp/cp"
    PATH="$T/heldcp:$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" >/dev/null 2>&1 & hp=$!
    i=0; until [ -n "$(find "$G" -name 'used.*')" ] || [ "$i" -ge 50 ]; do sleep 0.1; i=$((i + 1)); done
    [ "$i" -lt 50 ] && pass "stopped hook: it had claimed the entry" || fail "stopped hook: no claim seen"
    kill -TERM "$hp" 2>/dev/null; wait "$hp" 2>/dev/null
  else
    mkdir "$T/nocopy"; for b in cp mv; do printf '#!/bin/sh\nexit 1\n' > "$T/nocopy/$b"; chmod +x "$T/nocopy/$b"; done
    o=$(PATH="$T/nocopy:$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>/dev/null); denied "copy and rewrite both fail"
  fi
  run; [ "$(dec)" = allow ] && pass "$c hook: the next call uses the entry" || fail "$c hook: next call: $o"
done
# One stopped just after its rewrite has used the entry up: the claim stays, and the entry is not used again.
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$(($(date +%s) + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"; seal "$G/allow"
cp "$G/allow" "$T/again"; input "$TMPDIR/m.png" > "$TMPDIR/in"
mkdir "$T/latesig"; printf '#!/bin/sh\n"%s" "$@"; r=$?\nfor a; do :; done\ncase "$a" in */allow) kill -TERM "$PPID" ;; esac\nexit "$r"\n' "$(command -v mv)" > "$T/latesig/mv"; chmod +x "$T/latesig/mv"
o=$(PATH="$T/latesig:$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" 2>/dev/null); r=$?
[ "$r" = 143 ] && [ -z "$o" ] && pass "stopped after the rewrite: no reply, so Codex blocks the call" || fail "stopped after the rewrite: exit $r: $o"
{ ! grep -q m.png "$G/allow"; } && [ -n "$(find "$G" -name 'used.*')" ] && pass "stopped after the rewrite: the entry is gone and its claim stays" || fail "stopped after the rewrite: $(ls "$G")"
cp "$T/again" "$G/allow"
run; check_contract "stopped after the rewrite, entry put back"; denied "stopped after the rewrite, entry put back"

# 15l. A recorded review (review_only) spends no allow entry and writes no ledger line.
fresh
printf 'masked pixels' > "$TMPDIR/m.png"
printf '%s\t%s\t%s\n' "$((now + 200))" "$TMPDIR/m.png" "$(sha "$TMPDIR/m.png")" > "$G/allow"
printf '{"session_id":"s1","cwd":"/work","review_only":true,"tool_name":"view_image","tool_input":{"path":"%s"}}' "$TMPDIR/m.png" > "$TMPDIR/in"; run
check_contract "review_only"; denied "review_only"
grep -q "$TMPDIR/m.png" "$G/allow" && pass "review_only: entry not spent" || fail "review_only: entry spent"
grep -q -- '--no-ledger' "$FAKE_LOG" && pass "review_only: read with --no-ledger" || fail "review_only argv: $(cat "$FAKE_LOG")"
grep -q -- '--note-passthrough' "$FAKE_LOG" && fail "review_only: passthrough noted" || pass "review_only: no passthrough note"

# 15m. environment_id false is still an environment_id.
fresh
printf '{"session_id":"s1","cwd":"/work","tool_name":"view_image","tool_input":{"path":"/tmp/shot.png","environment_id":false}}' > "$TMPDIR/in"; run
check_contract "environment_id false"; denied "environment_id false"; not_called "environment_id false"

# 15n. A reply that cannot be written exits 2, so Codex blocks the call.
fresh
input /tmp/shot.png > "$TMPDIR/in"
# No env(1) in between: a Rust env (uutils, Ubuntu 26.04) reopens a closed stdout on /dev/null.
(PATH="$fake:$PATH" "$HS" "$hook" <"$TMPDIR/in" >&- 2>/dev/null); code=$?
[ "$code" = 2 ] && pass "closed stdout: exit 2" || fail "closed stdout: exit $code"

# Grant consumption tests use a new private home for each fake-binary invocation.
mask_fixture() {
  m="$TMPDIR/m.png"
  printf 'masked fixture' > "$m"
  printf '%s\t%s\t%s\n' "$(( $(date +%s) + 300 ))" "$m" "$(sha "$m")" > "$G/allow"
  seal "$G/allow"
  input "$m" > "$TMPDIR/in"
}
for state in missing linked wrong_mode relative legacy; do
  fresh
  mask_fixture
  case "$state" in
    missing) mv "$G" "$T/held" ;;
    linked) mv "$G" "$T/held"; ln -s "$T/held" "$G" ;;
    wrong_mode) chmod 755 "$G" ;;
    relative) CHEAPSHOT_HOME=relative ;;
    legacy) mv "$G/allow" "$TMPDIR/cheapshot-allow" ;;
  esac
  run
  denied "$state grant directory"; has_reason "$state grants" "hello world"
  case "$state" in
    missing) [ ! -e "$G" ] && pass "missing directory stays missing" || fail "created grants directory" ;;
    linked) has_msg "linked directory" "remove it" ;;
    wrong_mode) has_msg "wrong mode" "chmod 700" ;;
    legacy) has_msg "legacy entry" "no longer looks" ;;
  esac
  case "$(reason)" in *grants*|*"no longer looks"*) fail "$state grant details in model reason" ;; esac
done

fresh
for cwd in 'null' 'false' '""' '"relative"' '"/a\u007fb"' '"/a\nb"'; do
  printf '{"tool_name":"view_image","tool_input":{"path":"a.png"},"cwd":%s}\n' "$cwd" > "$T/in"
  run; denied "invalid relative-path cwd"; not_called "invalid relative-path cwd"
done

fresh
for suffix in txt pdf; do
  printf 'target-marker' > "$T/sample.$suffix"
  ln -s "$T/sample.$suffix" "$T/link-$suffix.png"
  input "$T/link-$suffix.png" > "$T/in"; run
  denied "$suffix link"; not_called "$suffix link"
  case "$o" in *target-marker*) fail "$suffix target text disclosed" ;; esac
done
printf '%%PDF-1.7\n' > "$T/document.png"
input "$T/document.png" > "$T/in"; run
has_reason "PDF header" "cheapshot_ocr"; not_called "PDF header"

fresh
input "$T/image.png" > "$T/in"
for result in '[]' '[false]' '[{"text":"legacy-marker"}]' '[{"retried":false,"text":"legacy-marker"}]'; do
  run FAKE_RAW="{\"results\":$result}" FAKE_NOTEXT=1
  denied "ambiguous image-only fallback"
  case "$o" in *legacy-marker*) fail "legacy text disclosed" ;; esac
done
run FAKE_NOTEXT=1 FAKE_RAW='{"results":[{"ocr_status":"ok","retried":false,"text":"image-marker"}]}'
has_reason "fallback with image OCR status" "image-marker"
run FAKE_EXIT=3
fail_closed "binary exit 3" "could not read"

# CHE-876: age only the directory to model a fresh claim made after the age check.
fresh; mask_fixture
mkdir "$G/allow.lock"; : > "$G/allow.lock/owner"
touch -t 202001010000 "$G/allow.lock"
run
check_contract "CHE-876: fresh owner"; denied "CHE-876: fresh owner"
[ -f "$G/allow.lock/owner" ] && pass "CHE-876: fresh owner preserved" || fail "CHE-876: live owner removed"
grep -qF "$m" "$G/allow" && pass "CHE-876: entry kept" || fail "CHE-876: entry spent under another holder's lock"

# A fresh owner in an old break lock leaves the stale lock to that breaker.
fresh; mask_fixture
mkdir "$G/allow.lock" "$G/allow.lock.break"; : > "$G/allow.lock.break/owner"
touch -t 202001010000 "$G/allow.lock" "$G/allow.lock.break"
run
check_contract "CHE-876: fresh breaker"; denied "CHE-876: fresh breaker"
[ -f "$G/allow.lock.break/owner" ] && [ -d "$G/allow.lock" ] && pass "CHE-876: fresh breaker preserved" || fail "CHE-876: break claim or lock removed"

# Both readers share one owner claim, even with a mkdir that reports an existing
# directory as success (the compatibility case covered by the Claude hook).
liar="$ROOT/mkdir-compat"; mkdir "$liar"
printf '#!/bin/sh\n"%s" "$@" 2>/dev/null\n[ -d "$1" ]\n' "$(command -v mkdir)" > "$liar/mkdir"
chmod +x "$liar/mkdir"
for claim in lock breaker stale_breaker; do
  fresh; mask_fixture
  mkdir "$G/allow.lock"; : > "$G/allow.lock/owner"
  if [ "$claim" != lock ]; then
    mkdir "$G/allow.lock.break"; : > "$G/allow.lock.break/owner"
    touch -t 202001010000 "$G/allow.lock/owner" "$G/allow.lock"
    [ "$claim" != stale_breaker ] || touch -t 202001010000 "$G/allow.lock.break/owner" "$G/allow.lock.break"
  fi
  run_path "$liar:$fake:$PATH"
  if [ "$claim" = stale_breaker ]; then
    [ "$(dec)" = allow ] && [ ! -e "$G/allow.lock.break" ] && pass "stale breaker cleared" || fail "stale breaker"
  else
    denied "$claim held"; [ -s "$G/allow" ] && [ -f "$G/allow.lock/owner" ] && pass "$claim owner preserved" || fail "$claim lost"
  fi
done
fresh; mask_fixture
PATH="$liar:$fake:$PATH" "$HS" "$hook" < "$T/in" > "$T/a" 2>"$T/err-a" & pid_a=$!
PATH="$liar:$fake:$PATH" "$HS" "$hook" < "$T/in" > "$T/b" 2>"$T/err-b" & pid_b=$!
wait "$pid_a"; wait "$pid_b"
if jq -es 'map(.hookSpecificOutput.permissionDecision) | sort == ["allow","deny"]' "$T/a" "$T/b" >/dev/null; then
  pass "parallel hooks consume a single grant"
else fail "parallel grant consumption"; fi

fresh; mask_fixture
mkdir "$T/check"
cat > "$T/check/cheapshot" <<'STUB'
#!/bin/sh
if [ "$1" = --version ] && [ -d "$CHEAPSHOT_HOME/grants/allow.lock" ]; then exit 1; fi
exec "$FAKE_BINARY" "$@"
STUB
chmod +x "$T/check/cheapshot"
export FAKE_BINARY="$fake/cheapshot"
run_path "$T/check:$fake:$PATH"
[ "$(dec)" = allow ] && [ "$(grep -cx -- '--version' "$FAKE_LOG")" = 1 ] && pass "mask version checked once before lock" || fail "mask pre-probe"
mask_fixture; : > "$FAKE_LOG"; input "$T/unrelated.png" > "$T/in"; run
# The one --version is the probe that picks the binary; the mask check reuses it.
[ "$(grep -cx -- '--version' "$FAKE_LOG")" = 1 ] && pass "unrelated entry: only the pick probes the version" || fail "unrelated version probe: $(cat "$FAKE_LOG")"

# Interrupt only after the hash helper starts inside the critical section.
fresh; mask_fixture
mkdir "$T/slow"
printf '#!/bin/sh\n: > "$TMPDIR/hashing"\nsleep 1\nexec "%s" "$@"\n' "$(command -v shasum)" > "$T/slow/shasum"
chmod +x "$T/slow/shasum"
PATH="$T/slow:$fake:$PATH" "$HS" "$hook" < "$T/in" > "$T/out" 2>"$T/err" & hp=$!
i=0; while [ ! -e "$T/hashing" ] && [ "$i" -lt 100 ]; do sleep 0.05; i=$((i+1)); done
if [ -e "$T/hashing" ]; then kill -TERM "$hp"; else fail "signal: lock never reached"; fi
wait "$hp"; status=$?
[ "$status" = 143 ] && [ ! -s "$T/out" ] && [ ! -e "$G/allow.lock" ] && pass "TERM exits 143 and releases grant lock" || fail "TERM cleanup, exit $status"

# A failed rewrite allocation must release the lock before the OCR binary starts.
fresh; mask_fixture
mkdir "$T/no-rewrite"
cat > "$T/no-rewrite/mktemp" <<'STUB'
#!/bin/sh
case "$1" in "$CHEAPSHOT_HOME"/grants/allow.XXXXXX) exit 1 ;; esac
exec "$REAL_MKTEMP" "$@"
STUB
cat > "$T/no-rewrite/cheapshot" <<'STUB'
#!/bin/sh
[ ! -d "$CHEAPSHOT_HOME/grants/allow.lock" ] || exit 1
exec "$FAKE_BINARY" "$@"
STUB
chmod +x "$T/no-rewrite/mktemp" "$T/no-rewrite/cheapshot"
export REAL_MKTEMP; REAL_MKTEMP=$(command -v mktemp)
run_path "$T/no-rewrite:$fake:$PATH"
has_reason "allocation failure released lock before OCR" "hello world"
[ -s "$G/allow" ] && pass "allocation failure preserves entry" || fail "allocation failure lost entry"

for fault in write rename; do
  fresh; mask_fixture
  mkdir "$T/cheapshot-allowed"
  copy="$T/cheapshot-allowed/stripped.png"
  printf 'stripped' > "$copy"
  { printf '0\t%s\tx\t%s\n' "$m" "$copy"
    printf '%s\t%s\n' "$((now+300))" "$m"
    cat "$G/allow"
    printf '%s\t/other.png\n' "$((now+300))"; } > "$T/original"
  cp "$T/original" "$G/allow"
  if [ "$fault" = rename ]; then
    command -v chflags >/dev/null || continue
    chflags uchg "$G/allow" || { fail "immutable fixture"; continue; }
    run; chflags nouchg "$G/allow"
  else
    mkdir "$T/fault"
    cat > "$T/fault/mktemp" <<'STUB'
#!/bin/sh
f=$("$REAL_MKTEMP" "$@") || exit 1
case "$f" in "$CHEAPSHOT_HOME"/grants/allow.*) chmod 400 "$f" || exit 1 ;; esac
printf '%s\n' "$f"
STUB
    chmod +x "$T/fault/mktemp"; export REAL_MKTEMP; REAL_MKTEMP=$(command -v mktemp)
    run_path "$T/fault:$fake:$PATH"
  fi
  denied "$fault failure"
  if cmp -s "$T/original" "$G/allow" && [ -f "$copy" ] && [ ! -e "$G/allow.lock" ] &&
     [ -z "$(find "$T" -name 'cheapshot-read.*' -o -name 'view.*' -o -name 'allow.??????')" ]; then pass "$fault failure rolls back"; else fail "$fault rollback"; fi
  case "$(msg)" in *"not honoured"*) fail "$fault left stale note" ;; esac
done

fresh; mask_fixture
mkdir "$T/cheapshot-allowed"
for name in bad good; do
  copy="$T/cheapshot-allowed/$name.png"; echo "$name" > "$copy"
  sum=$(sha "$copy"); [ "$name" = good ] || sum=wrong
  printf '%s\t%s\t%s\t%s\n' "$((now+300))" "$m" "$sum" "$copy"
done > "$G/allow"
run
[ "$(dec)" = allow ] && [ -z "$(ls -A "$T/cheapshot-allowed")" ] && pass "both spent copies removed on commit" || fail "two spent copies"
fresh; mask_fixture
run FAKE_NOSESSION=1
if [ "$(dec)" = allow ] && grep -qx -- '--note-passthrough allow --session s1' "$FAKE_LOG" && grep -qx -- '--note-passthrough allow' "$FAKE_LOG"; then pass "legacy note fallback"; else fail "legacy note fallback"; fi
fresh; mask_fixture
(PATH="$fake:$PATH" "$HS" "$hook" < "$T/in" >&- 2>/dev/null); code=$?
if [ "$code" = 2 ] && ! grep -q -- '--note-passthrough' "$FAKE_LOG"; then pass "allow stdout failure skips ledger"; else fail "allow stdout failure: exit $code"; fi

# An allow or mask entry with no seal is not used: the image is read as text, the file is left as
# it was, and the user is told to update.
fresh; mask_fixture
cp "$G/allow" "$T/allow.before"; rm "$G/allow"; cat "$T/allow.before" > "$G/allow"
NO_SEAL=1; run; unset NO_SEAL
[ "$(dec)" = deny ] && cmp -s "$G/allow" "$T/allow.before" && pass "seal: an unsealed entry is not used" || fail "seal: unsealed entry: $o"
case "$(printf '%s' "$o" | jq -r '.systemMessage // empty')" in *"brew upgrade"*) pass "seal: the user is told to update";; *) fail "seal: no note: $o";; esac
printf '%s\t%s\t%s\n' "$(( $(date +%s) - 10 ))" "$m" "$(sha "$m")" > "$G/allow"
NO_SEAL=1; run; unset NO_SEAL
case "$o" in *"brew upgrade"*) fail "seal: expired entry: told to update: $o";; *) pass "seal: an expired unsealed entry gives no update note";; esac
fresh; mask_fixture; : > "$G/._allow"; run; rm "$G/._allow"
case "$(dec) $o" in *"brew upgrade"*) fail "seal: disk: told to update: $o";; deny*"Mac-formatted disk"*) pass "seal: disk: the user is told why";; *) fail "seal: disk: $o";; esac
fresh; mask_fixture; head -c 1100000 /dev/zero | tr '\0' x >> "$G/allow"; run
[ "$(dec)" = deny ] && pass "seal: an oversized allow file is refused" || fail "seal: oversized allow file: $o"
# The hook seals its own rewrite: the second of two entries still works, once.
fresh; mask_fixture
m2="$TMPDIR/m2.png"; printf 'second fixture' > "$m2"
printf '%s\t%s\t%s\n' "$(( $(date +%s) + 300 ))" "$m2" "$(sha "$m2")" >> "$G/allow"; seal "$G/allow"
NO_SEAL=1
run; [ "$(dec)" = allow ] && pass "seal: the first of two entries is used" || fail "seal: first of two: $o"
input "$m2" > "$TMPDIR/in"
run; [ "$(dec)" = allow ] && pass "seal: the second works after the hook's rewrite" || fail "seal: second of two: $o"
run; [ "$(dec)" = deny ] && pass "seal: and only once" || fail "seal: second entry used twice: $o"
unset NO_SEAL

# 16. The hook never answers ask, and never a bare allow, anywhere in its source.
grep -n '"ask"' "$hook" && fail "the hook source contains \"ask\"" || pass "no \"ask\" in the hook source"
grep -n 'permissionDecision: *"ask"\|"permissionDecision":"ask"' "$hook" && fail "the hook can answer ask" || pass "the hook cannot answer ask"

echo
if [ "$fails" = 0 ]; then echo "all codex hook tests passed (${HOOK_SH:-sh})"; else echo "$fails failure(s) (${HOOK_SH:-sh})"; exit 1; fi
