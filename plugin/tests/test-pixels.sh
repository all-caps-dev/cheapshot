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
  export PIXELS_BIN
  cat > "$root/bin/cheapshot" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"
exec "$PIXELS_BIN" "$@"
EOF
  chmod +x "$root/bin/cheapshot"
  PATH="$root/bin:$PATH"
else
  mkdir "$root/bin"
  export FAKE_BIN="$here/fake-bin/cheapshot"
  cat > "$root/bin/cheapshot" <<'EOF'
#!/bin/sh
if [ "$1" = prompt-pixels ]; then
  cat > "$TMPDIR/prompt"
  # The canned binary otherwise invents a ticket even without a path.
  case "$(cat "$TMPDIR/prompt")" in '#pixels'|'#pixels raw') exit 0 ;; esac
  # Match the real binary, which includes the original path in its context.
  if [ -n "${TEST_SOURCE:-}" ]; then
    "$FAKE_BIN" "$@" < "$TMPDIR/prompt" | jq -c --arg src "$TEST_SOURCE" '
      .images[0].source = $src | .context = ("Masked copy of " + $src + " for #pixels: " + .context)'
    exit $?
  fi
  exec "$FAKE_BIN" "$@" < "$TMPDIR/prompt"
fi
exec "$FAKE_BIN" "$@"
EOF
  chmod +x "$root/bin/cheapshot"
  PATH="$root/bin:$PATH"
fi
export PATH
stamp="$root/cheapshot-$(id -u)/pixels.s1"
start_session() { echo '{"session_id":"s1"}' | ${HOOK_SH:-sh} "$hooks/cheapshot-warm.sh" session; }
submit() {
  jq -cn --arg cwd "$root" --arg p "$1" --arg s "${2:-s1}" '{cwd:$cwd,session_id:$s,prompt:$p,other:"#pixels shot.png"}' |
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
  unbound=$(printf '#pixels shot.png' | "$PIXELS_BIN" prompt-pixels --cwd "$root" --tool Read | jq -er '.images[0].masked')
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

# CHE-899. Exercise the actual handoff, including the bytes sent to Swift.
shot="$root/a 'quoted' shot.png"
cp "$root/shot.png" "$shot"
check "$(read_copy "$root/shot.png")" '.systemMessage|contains("#pixels to show the agent the image")'
check "$(read_copy "$shot")" '.systemMessage|contains("#pixels to show the agent the image")'
out=$(TEST_SOURCE="$shot" submit '#pixels')
printf '%s' "$out" | jq -e --arg name "${shot##*/}" '
  (.systemMessage | contains("cheapshot: #pixels used " + $name + " from the last Read.\n") and
    contains("custom rules may be missing")) and
  (.hookSpecificOutput.additionalContext | (contains($name) or contains("#pixels used")) | not)' >/dev/null
echo 'ok  bare binding names the file only to the person and preserves binary warnings'
copy=$(printf '%s' "$out" | jq -er '.hookSpecificOutput.additionalContext | capture("Read (?:tool on )?(?<path>/[^\\n]*?cheapshot-masked/[^\\n]*?\\.png)").path')
check "$(read_copy "$copy" s2)" '.hookSpecificOutput.permissionDecision=="deny"'
check "$(read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="allow"'
check "$(read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="deny"'
echo 'ok  bare keyword gives one masked view in the requesting session'
# Reading the masked copy superseded the original reference.
check "$(read_copy "$shot")" '.systemMessage|contains("#pixels to show the agent the image")'
out=$(submit '#pixels raw')
test ! -e "$CHEAPSHOT_HOME/grants/allow"
if [ -n "${PIXELS_BIN:-}" ]; then
  check "$out" '.systemMessage|contains("cheapshot allow")'
else
  test "$(cat "$root/prompt")" = "#pixels raw
[Attached image \"Read\" is saved at: $shot]"
  submit '#pixels shot.png' >/dev/null
  test "$(cat "$root/prompt")" = '#pixels shot.png'
  submit '#pixels [Image #1]' >/dev/null
  test "$(cat "$root/prompt")" = '#pixels [Image #1]'
  echo 'ok  newest Read wins, raw stays raw, explicit paths and pastes stay unchanged'
  : > "${stamp%/*}/pixels.s2"
  test -z "$(submit '#pixels' s2)"
  test -z "$(CHEAPSHOT_NO_PIXELS=1 submit '#pixels')"
  check "$(CHEAPSHOT_NO_PIXELS=1 read_copy "$shot")" '.systemMessage|contains("cheapshot allow")'
  check "$(read_copy "$shot")" '.systemMessage|contains("#pixels to show the agent the image")'
  mkdir "$root/slow"
  printf '#!/bin/sh\nexec sleep 20\n' > "$root/slow/shasum"
  chmod +x "$root/slow/shasum"
  start=$(date +%s)
  test -z "$(PATH="$root/slow:$PATH" submit '#pixels')"
  elapsed=$(( $(date +%s) - start ))
  test "$elapsed" -ge 4 && test "$elapsed" -lt 12 || exit 1
  test "$(cat "$root/prompt")" = '#pixels'
  echo 'ok  stalled hash falls back to the unchanged prompt within the hook budget'
  # Invalidate while hashing, even when the image bytes are unchanged.
  cat > "$root/slow/shasum" <<'EOF'
#!/bin/sh
: > "$CHEAPSHOT_HOME/recent/last.s1"
exec /usr/bin/shasum "$@"
EOF
  test -z "$(PATH="$root/slow:$PATH" submit '#pixels')"
  test "$(cat "$root/prompt")" = '#pixels'
  echo 'ok  a reference invalidated during hashing cannot bind'
  check "$(read_copy "$shot")" '.systemMessage|contains("#pixels to show the agent the image")'
  printf changed > "$shot"
  test -z "$(submit '#pixels')"
  record="$CHEAPSHOT_HOME/recent/last.s1"
  jq '.at -= 300' "$record" > "$root/old"
  cp "$root/old" "$record"
  cp "$root/shot.png" "$shot"
  test -z "$(submit '#pixels')"
  echo 'ok  wrong session, disabled, changed and expired references cannot select an image'
fi

if [ -z "${PIXELS_BIN:-}" ]; then
  no_binding() {
    test -z "$(submit '#pixels')"
    test "$(cat "$root/prompt")" = '#pixels'
  }
  check "$(read_copy "$shot")" '.systemMessage|contains("#pixels to show the agent the image")'
  cp "$shot" "$root/b].png"
  check "$(read_copy "$root/b].png")" '.hookSpecificOutput.permissionDecisionReason|contains("#pixels with")'
  no_binding
  echo 'ok  closing bracket clears the previous reference'
  check "$(read_copy "$shot")" '.systemMessage|contains("#pixels to show the agent the image")'
  check "$(FAKE_EXIT=2 read_copy "$root/shot.png")" '.hookSpecificOutput.permissionDecision=="deny"'
  no_binding
  echo 'ok  an early denial clears the previous reference'
  check "$(read_copy "$shot")" '.systemMessage|contains("#pixels to show the agent the image")'
  check "$(read_copy "$root/b
.png")" '.hookSpecificOutput.permissionDecision=="deny"'
  no_binding
  echo 'ok  an ambiguous image Read clears the previous reference'
  FAKE_SLEEP=2 read_copy "$shot" > "$root/slow-read" & slow_read=$!
  i=0
  while [ -z "$(find "$CHEAPSHOT_HOME/recent" -name 'read.*')" ] && [ "$i" -lt 50 ]; do
    sleep 0.05
    i=$((i+1))
  done
  test "$i" -lt 50
  check "$(read_copy "$root/b].png")" '.hookSpecificOutput.permissionDecision=="deny"'
  wait "$slow_read"
  no_binding
  echo 'ok  an older Read finishing late cannot restore its reference'
fi
