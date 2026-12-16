#!/bin/sh
# Run with PIXELS_BIN=/absolute/path/to/cheapshot for the real CHE-836 probe.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
hooks="$here/../hooks"
root=$(mktemp -d)
trap 'rm -rf "${root:?}"' EXIT
export TMPDIR="$root" CHEAPSHOT_HOME="$root/config" FAKE_LOG="$root/calls" CHEAPSHOT_NO_WARM=1
unset CHEAPSHOT_RULES CHEAPSHOT_NO_PIXELS CHEAPSHOT_PASSTHROUGH
mkdir "$CHEAPSHOT_HOME"
cp "$hooks/warm-up.png" "$root/shot.png"
printf '%s\n' '{"version":2,"Rules":[{"name":"acme","pattern":"acme-[0-9]{6}"}]}' > "$CHEAPSHOT_HOME/rules.json"
if [ -n "${PIXELS_BIN:-}" ]; then
  mkdir "$root/bin"
  export PIXELS_BIN PIXELS_RETRIES="${PIXELS_RETRIES:-}"
  # prompt-pixels warms Vision and masks inside one fixed 40 s budget, which a slow hosted macOS
  # runner can use up. As in scripts/check-mask.sh, a "timeout" answer is retried once with the
  # same prompt bytes; any other answer or exit code passes through unchanged.
  cat > "$root/bin/cheapshot" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"
[ "$1" = prompt-pixels ] || exec "$PIXELS_BIN" "$@"
in=$(mktemp "$TMPDIR/prompt.XXXXXX")
cat > "$in"
out=$("$PIXELS_BIN" "$@" < "$in") || { rc=$?; printf '%s\n' "$out"; exit "$rc"; }
if [ "$(printf '%s' "$out" | jq -r '.images[0].status // empty' 2>/dev/null)" = timeout ]; then
  echo "prompt-pixels timed out, trying once more" >&2
  [ -z "$PIXELS_RETRIES" ] || echo retry >> "$PIXELS_RETRIES"
  out=$("$PIXELS_BIN" "$@" < "$in") || { rc=$?; printf '%s\n' "$out"; exit "$rc"; }
fi
printf '%s\n' "$out"
EOF
  chmod +x "$root/bin/cheapshot"
  PATH="$root/bin:$PATH"
else
  PATH="$here/fake-bin:$PATH"
fi
export PATH
stamp="$root/cheapshot-$(id -u)/pixels.s1"
start_session() { echo '{"session_id":"s1"}' | ${HOOK_SH:-sh} "$hooks/cheapshot-warm.sh" session; }
submit() {
  jq -cn --arg cwd "$root" --arg p "$1" '{cwd:$cwd,session_id:"s1",prompt:$p,other:"#pixels shot.png"}' |
    ${HOOK_SH:-sh} "$hooks/cheapshot-pixels.sh"
}
read_copy() {
  jq -cn --arg f "$1" --arg s "${2:-s1}" '{session_id:$s,tool_name:"Read",tool_input:{file_path:$f,limit:3}}' |
    ${HOOK_SH:-sh} "$hooks/cheapshot-read.sh" 2>/dev/null
}
check() { printf '%s' "$1" | jq -e "$2" >/dev/null || { echo "FAIL $2: $1"; exit 1; }; }
no_session() {
  before=$(grep -c '^mask --redeem ' "$FAKE_LOG" || :)
  result=$(jq -cn --arg f "$1" '{tool_name:"Read",tool_input:{file_path:$f}}' |
    ${HOOK_SH:-sh} "$hooks/cheapshot-read.sh" 2>/dev/null)
  check "$result" '.hookSpecificOutput.permissionDecision=="deny"'
  test "$before" = "$(grep -c '^mask --redeem ' "$FAKE_LOG" || :)"
}
fallback='.hookSpecificOutput.permissionDecisionReason | contains("ask the user to approve it") and (contains("#pixels")|not)'
test -x "$hooks/cheapshot-pixels.sh"
jq -e '.hooks.UserPromptSubmit[].hooks[] | select(.timeout==50 and (.command|endswith("/hooks/cheapshot-pixels.sh")))' "$hooks/hooks.json" >/dev/null
if [ -z "${PIXELS_BIN:-}" ]; then
  (FAKE_NO_PIXELS=1 start_session)
  test ! -e "$stamp" && test -z "$(submit '#pixels shot.png')" || exit 1
  check "$(FAKE_NO_PIXELS=1 read_copy "$root/shot.png")" "$fallback"
  echo 'ok  old binary leaves the prompt alone and gives no keyword hint'
fi
(CHEAPSHOT_NO_PIXELS=1 start_session)
test -f "$stamp"
if [ -z "${PIXELS_BIN:-}" ]; then
  check "$(FAKE_EMPTY_NOTICE=1 submit '#pixels shot.png')" '(has("systemMessage")|not) and (.hookSpecificOutput.additionalContext|contains("Read"))'
  chmod 755 "${stamp%/*}"
  test -z "$(submit '#pixels shot.png')"
  check "$(read_copy "$root/shot.png")" "$fallback"
  chmod 700 "${stamp%/*}"
  echo 'ok  empty notice omitted and loose stamp directory ignored'
fi
test -z "$(CHEAPSHOT_NO_PIXELS=1 submit '#pixels shot.png')"
test -z "$(submit 'ordinary')"
echo 'ok  off keeps the stamp and only prompt text can trigger a mask'
out=$(submit '#pixels shot.png')
check "$out" '(.systemMessage | contains("custom rules may be missing")) and
  (.hookSpecificOutput | .hookEventName=="UserPromptSubmit" and
  (.additionalContext | contains("Read") and (contains("custom rules may be missing")|not)))'
echo 'ok  CHE-836 default Rules typo reaches only the person'
copy=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext | capture("Read (?:tool on )?(?<path>/[^\\n]*?cheapshot-masked/[^\\n]*?\\.png)").path')
test -f "$copy"
test ! -e "$CHEAPSHOT_HOME/grants/allow"
check "$(read_copy "$root/shot.png")" '.hookSpecificOutput.permissionDecision=="deny"'
check "$(CHEAPSHOT_NO_PIXELS=1 read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="deny"'
no_session "$copy"
check "$(read_copy "$copy" s2)" '.hookSpecificOutput.permissionDecision=="deny"'
echo 'ok  original, disabled, sessionless and wrong-session Reads leave the ticket alone'
out=$(read_copy "$copy")
check "$out" '.hookSpecificOutput | .permissionDecision=="allow" and .updatedInput.limit==3'
cmp "$copy" "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.updatedInput.file_path')"
check "$(read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="deny"'
echo 'ok  one checked view, then denied'
if [ -z "${PIXELS_BIN:-}" ]; then
  grep -Fx "prompt-pixels --cwd $root --session s1 --tool Read" "$FAKE_LOG" >/dev/null
  grep -Fx "mask --redeem $copy --via read_hook --session s1" "$FAKE_LOG" >/dev/null
  test "$(grep -cx 'masked read_hook s1' "$FAKE_LOG")" = 1
  if grep -Eq '^allow |--note-passthrough' "$FAKE_LOG"; then exit 1; fi
  out=$(FAKE_NO_PIXELS=1 read_copy "$copy")
  check "$out" '.hookSpecificOutput.permissionDecision=="deny" and (.systemMessage|contains("brew upgrade"))'
  echo 'ok  redemption logs masked once and old binaries fail closed'
else
  # No --session creates the same unbound ticket as a terminal mask.
  unbound=$(printf '#pixels shot.png' | cheapshot prompt-pixels --cwd "$root" --tool Read | jq -er '.images[0].masked')
  no_session "$unbound"
  check "$(read_copy "$unbound")" '.hookSpecificOutput.permissionDecision=="allow"'
  grep -Fx "mask --redeem $unbound --via read_hook --session s1" "$FAKE_LOG" >/dev/null
  check "$(read_copy "$unbound")" '.hookSpecificOutput.permissionDecision=="deny"'
  echo 'ok  unbound ticket survives missing session and works once for s1'
fi

if [ -z "${PIXELS_BIN:-}" ]; then
  printf sentinel > "$root/sentinel"
  ln -s "$root/sentinel" "${stamp%/*}/pixels.link"
  echo '{"session_id":"link"}' | ${HOOK_SH:-sh} "$hooks/cheapshot-warm.sh" session
  test "$(cat "$root/sentinel")" = sentinel
  mkdir "$root/no-jq"
  ln -s "$(command -v cheapshot)" "$root/no-jq/cheapshot"
  echo '{"prompt":"#pixels shot.png"}' | PATH="$root/no-jq" /bin/sh "$hooks/cheapshot-pixels.sh" > "$root/silent"
  test ! -s "$root/silent"
  echo 'ok  symlink stamp untouched and missing jq silent'

  ticket_copy() { submit '#pixels shot.png' | jq -er '.hookSpecificOutput.additionalContext | ltrimstr("Read ")'; }
  copy=$(ticket_copy)
  printf changed > "$copy"
  check "$(read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="deny"'
  copy=$(ticket_copy)
  read_copy "$copy" > "$root/first" & first=$!
  read_copy "$copy" > "$root/second" & second=$!
  wait "$first"; wait "$second"
  jq -se 'map(.hookSpecificOutput.permissionDecision) | sort == ["allow","deny"]' "$root/first" "$root/second" >/dev/null
  echo 'ok  changed copy denied and concurrent Reads have one winner'
fi
