#!/bin/sh
# Run with PIXELS_BIN=/absolute/path/to/cheapshot for the real CHE-836 probe.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
hooks="$here/../hooks"
seal_dir="$here"; . "$here/seal.sh"
# CHE-920: the cheapshot home lives in this root, and the hook refuses one under /tmp (mktemp's
# default on Linux), so it is made in /var/tmp.
root=$(mktemp -d /var/tmp/cheapshot-test.XXXXXX)
trap 'rm -rf "${root:?}"' EXIT
# CHE-920: the cheapshot home must sit outside $TMPDIR, as it does for real.
export TMPDIR="$root/tmp" CHEAPSHOT_HOME="$root/config" FAKE_LOG="$root/calls" CHEAPSHOT_NO_WARM=1
unset CHEAPSHOT_RULES CHEAPSHOT_NO_PIXELS CHEAPSHOT_PASSTHROUGH
mkdir "$TMPDIR" "$CHEAPSHOT_HOME"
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
  chmod +x "$root/bin/cheapshot"; cp "$here/fake-bin/cheapturn" "$root/bin/"
  PATH="$root/bin:$PATH"
else
  mkdir "$root/bin"
  export FAKE_BIN="$here/fake-bin/cheapshot"
  cat > "$root/bin/cheapshot" <<'EOF'
#!/bin/sh
if [ "$1" = prompt-pixels ]; then
  cat > "$TMPDIR/prompt"
  printf '\n' >> "$TMPDIR/prompt"
  # The canned binary otherwise invents a ticket even without a path.
  case "$(cat "$TMPDIR/prompt")" in '#pixels'|'#pixels raw') exit 0 ;; esac
  case "${FAKE_PAGE:-}" in
    fail) exit 1 ;;
    empty) echo '{"context":"","notice":"","images":[]}'; exit 0 ;;
    malformed) echo '{'; exit 0 ;;
  esac
  # Model Swift's per-image output, including the source paths that must
  # be removed from the model context while retaining all masked paths.
  if grep -q '^\[Attached image "Read" is saved at: ' "$TMPDIR/prompt"; then
    sed -n 's/^\[Attached image "Read" is saved at: \(.*\)]$/\1/p' "$TMPDIR/prompt" |
      while IFS= read -r src; do
        case "${FAKE_PAGE:-}:$src" in
          partial:*/e.png|timeout:*)
            jq -cn --arg src "$src" '{images:[{source:$src,status:"timeout",masked:null}],
              context:("No masked copy of " + $src),notice:"mask timed out"}'
            continue ;;
        esac
        "$FAKE_BIN" "$@" < "$TMPDIR/prompt" | jq -c --arg src "$src" '
          .images[0].source = $src | .context = ("Masked copy of " + $src + " for #pixels: " + .context)'
      done | jq -cs '{images:map(.images[0]),context:(map(.context)|join("\n")),notice:.[0].notice}'
    exit $?
  fi
  exec "$FAKE_BIN" "$@" < "$TMPDIR/prompt"
fi
exec "$FAKE_BIN" "$@"
EOF
  chmod +x "$root/bin/cheapshot"; cp "$here/fake-bin/cheapturn" "$root/bin/"
  PATH="$root/bin:$PATH"
fi
export PATH
stamp="$TMPDIR/cheapshot-$(id -u)/pixels.s1"
start_session() { echo '{"session_id":"s1"}' | ${HOOK_SH:-sh} "$hooks/cheapshot-warm.sh" session; }
submit() {
  jq -cn --arg cwd "$root" --arg p "$1" --arg s "${2:-s1}" '{cwd:$cwd,session_id:$s,prompt:$p,other:"#pixels shot.png"}' |
    ${HOOK_SH:-sh} "$hooks/cheapshot-pixels.sh"
}
read_copy() {
  jq -cn --arg f "$1" --arg s "${2:-s1}" '{session_id:$s,tool_name:"Read",tool_input:{file_path:$f,limit:3}}' |
    ${HOOK_SH:-sh} "$hooks/cheapshot-read.sh" 2>/dev/null
}
check() { [ -n "$1" ] && printf '%s' "$1" | jq -e "$2" >/dev/null || { echo "FAIL $2: $1"; exit 1; }; }
no_session() {
  before=$(grep -c '^mask --redeem ' "$FAKE_LOG" || :)
  result=$(jq -cn --arg f "$1" '{tool_name:"Read",tool_input:{file_path:$f}}' |
    ${HOOK_SH:-sh} "$hooks/cheapshot-read.sh" 2>/dev/null)
  check "$result" '.hookSpecificOutput.permissionDecision=="deny"'
  test "$before" = "$(grep -c '^mask --redeem ' "$FAKE_LOG" || :)"
}
fallback='.hookSpecificOutput.permissionDecisionReason | contains("ask the user to approve it") and (contains("#pixels")|not)'
test -x "$hooks/cheapshot-pixels.sh"
jq -e '.hooks.UserPromptSubmit[].hooks[] | select(.timeout==60 and (.command|endswith("/hooks/cheapshot-pixels.sh")))' "$hooks/hooks.json" >/dev/null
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
  grep -Fx "mask --redeem $copy --via read_hook --session s1 --sha256 --sealed" "$FAKE_LOG" >/dev/null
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
  grep -Fx "mask --redeem $unbound --via read_hook --session s1 --sha256 --sealed" "$FAKE_LOG" >/dev/null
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

  ticket_fail() { printf 'FAIL ticket: %s\n' "$1" >&2; exit 1; }
  ticket_copy() {
    reply=$(submit '#pixels shot.png') || ticket_fail "$1 prompt failed"
    path=$(printf '%s' "$reply" | jq -er '
      .hookSpecificOutput.additionalContext | strings | select(startswith("Read /")) | ltrimstr("Read ")
    ') || ticket_fail "$1 missing or malformed Read context"
    test -f "$path" || ticket_fail "$1 missing masked copy"
    printf '%s\n' "$path"
  }
  copy=$(ticket_copy changed) || exit 1
  printf changed > "$copy" || ticket_fail "could not modify the copy"
  changed=$(read_copy "$copy") || ticket_fail "changed-copy Read failed"
  printf '%s' "$changed" | jq -es 'length == 1 and .[0].hookSpecificOutput.permissionDecision == "deny"' >/dev/null ||
    ticket_fail "changed copy was not denied"
  # CHE-912: the two racing Reads run with a mkdir that exits 0 whenever the directory exists
  # afterwards, the way uutils mkdir 0.8.0 on Ubuntu 26.04 runners can answer both racers (uutils
  # issue 13970). A ticket claim that leans on mkdir then gives two winners on every runner, not
  # one run in a few. PIXELS_RACE_ROUNDS repeats the race with a fresh ticket each round
  # (default 3); CHE-912 was checked at 500.
  # The real mkdir is found on PATH before the shim goes in front of it, not assumed at /bin, and
  # is reached through a link beside the shim, so its path is never pasted into shell text. The
  # link keeps the name mkdir: a multicall coreutils (uutils) picks the tool by that name.
  real_mkdir=$(command -v mkdir) || ticket_fail "mkdir not found"
  # A relative PATH entry or a mkdir builtin would leave the link dangling.
  case "$real_mkdir" in /*) ;; *) ticket_fail "mkdir is not an absolute path: $real_mkdir" ;; esac
  mkdir -p "$root/racy-mkdir/real"
  ln -s "$real_mkdir" "$root/racy-mkdir/real/mkdir"
  cat > "$root/racy-mkdir/mkdir" <<'SHIM'
#!/bin/sh
for last in "$@"; do :; done
"${0%/*}/real/mkdir" "$@" 2>/dev/null && exit 0
[ -d "$last" ]
SHIM
  chmod +x "$root/racy-mkdir/mkdir"
  decision() {
    jq -ers 'select(length == 1) | .[0].hookSpecificOutput.permissionDecision | strings' "$root/$1" ||
      ticket_fail "$1 concurrent Read missing a single valid decision"
  }
  rounds=${PIXELS_RACE_ROUNDS-3}
  # A zero, empty or non-number count would skip every race and still print ok.
  case "$rounds" in ''|*[!0-9]*|0*) ticket_fail "PIXELS_RACE_ROUNDS must be a positive integer, got '$rounds'" ;; esac
  round=0
  while [ "$round" -lt "$rounds" ]; do
    round=$((round + 1))
    copy=$(ticket_copy "concurrent round $round") || exit 1
    PATH="$root/racy-mkdir:$PATH" read_copy "$copy" > "$root/first" & first=$!
    PATH="$root/racy-mkdir:$PATH" read_copy "$copy" > "$root/second" & second=$!
    first_rc=0; second_rc=0
    wait "$first" || first_rc=$?
    wait "$second" || second_rc=$?
    [ "$first_rc" = 0 ] && [ "$second_rc" = 0 ] ||
      ticket_fail "round $round concurrent Read exit codes: first=$first_rc second=$second_rc"
    one=$(decision first) || exit 1
    two=$(decision second) || exit 1
    case "$one:$two" in
      allow:deny|deny:allow) ;;
      *) ticket_fail "round $round expected one winner, got first=$one second=$two" ;;
    esac
  done
  echo "ok  changed copy denied and concurrent Reads have one winner ($rounds rounds, racy mkdir)"
fi

# CHE-899. Start a clean batch, then check the person and model outputs.
shot="$root/a 'quoted' shot.png"
cp "$root/shot.png" "$shot"
hinted() { check "$(read_copy "$1")" '.systemMessage|contains("#pixels to show the agent ")'; }
reset_prompt() { test -z "$(submit 'ordinary')"; }
no_binding() {
  test -z "$(submit '#pixels')"
  test "$(cat "$TMPDIR/prompt")" = '#pixels'
}
reset_prompt
hinted "$root/shot.png"
hinted "$shot"
out=$(submit '#pixels')
printf '%s' "$out" | jq -e --arg name "${shot##*/}" '
  (.systemMessage | contains("cheapturn: showing " + $name + ", shot.png\n") and
    contains("custom rules may be missing")) and
  (.hookSpecificOutput.additionalContext | (contains($name) or contains("shot.png") or contains("cheapturn: showing")) | not)
  and ([.hookSpecificOutput.additionalContext | scan("cheapshot-masked/")] | length == 2)' >/dev/null
echo 'ok  both original names only to person, warnings and both masked paths preserved'
copy=$(printf '%s' "$out" | jq -er '.hookSpecificOutput.additionalContext | capture("Read (?:tool on )?(?<path>/[^\\n]*?cheapshot-masked/[^\\n]*?\\.png)").path')
check "$(read_copy "$copy" s2)" '.hookSpecificOutput.permissionDecision=="deny"'
check "$(read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="allow"'
check "$(read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="deny"'
echo 'ok  bare keyword gives one masked view in the requesting session'
hinted "$shot"
out=$(submit '#pixels raw')
test ! -e "$CHEAPSHOT_HOME/grants/allow"
if [ -n "${PIXELS_BIN:-}" ]; then
  check "$out" '.systemMessage|contains("cheapturn allow")'
  exit 0
fi
test "$(cat "$TMPDIR/prompt")" = "#pixels raw
[Attached image \"Read\" is saved at: $shot]"
hinted "$shot"
submit '#pixels shot.png' >/dev/null
test "$(cat "$TMPDIR/prompt")" = '#pixels shot.png'
# A picture named with @ is the same file as its plain path; an email address is left alone.
submit '@shot.png #pixels @"my shot.png" a@b.co' >/dev/null
test "$(cat "$TMPDIR/prompt")" = 'shot.png #pixels "my shot.png" a@b.co'
no_binding
hinted "$shot"
submit '#pixels [Image #1]' >/dev/null
test "$(cat "$TMPDIR/prompt")" = '#pixels [Image #1]'
no_binding
echo 'ok  raw stays raw, explicit paths and pastes stay unchanged and reset the batch'
: > "${stamp%/*}/pixels.s2"
hinted "$shot"
test -z "$(submit '#pixels' s2)"
test -z "$(CHEAPSHOT_NO_PIXELS=1 submit '#pixels')"
check "$(CHEAPSHOT_NO_PIXELS=1 read_copy "$shot")" '.systemMessage|contains("cheapturn allow")'
mkdir "$root/slow"
printf '#!/bin/sh\nexec sleep 20\n' > "$root/slow/shasum"
chmod +x "$root/slow/shasum"
start=$(date +%s)
test -z "$(PATH="$root/slow:$PATH" submit '#pixels')"
elapsed=$(( $(date +%s) - start ))
test "$elapsed" -ge 4 && test "$elapsed" -lt 12 || exit 1
test "$(cat "$TMPDIR/prompt")" = '#pixels'
check "$(submit '#pixels')" '.systemMessage | startswith("cheapturn: showing ")'
no_binding
echo 'ok  stalled hash leaves the reference available for one successful retry'
hinted "$shot"
cat > "$root/slow/shasum" <<'EOF'
#!/bin/sh
: > "$CHEAPSHOT_HOME/recent/batch.s1"
exec /usr/bin/shasum "$@"
EOF
test -z "$(PATH="$root/slow:$PATH" submit '#pixels')"
test "$(cat "$TMPDIR/prompt")" = '#pixels'
echo 'ok  a reference invalidated during hashing cannot bind'
reset_prompt
hinted "$shot"
printf changed > "$shot"
no_binding
cp "$root/shot.png" "$shot"
hinted "$shot"
record="$CHEAPSHOT_HOME/recent/batch.s1"
jq '.items[0].at -= 300' "$record" > "$root/old"
cp "$root/old" "$record"; seal "$record"
no_binding
echo 'ok  wrong session, disabled, changed and expired references cannot select an image'
hinted "$shot"
reset_prompt
cp "$shot" "$root/b].png"
check "$(read_copy "$root/b].png")" '.hookSpecificOutput.permissionDecisionReason|contains("#pixels with")'
no_binding
echo 'ok  closing bracket cannot revive a previous batch'
hinted "$shot"
reset_prompt
check "$(FAKE_EXIT=2 read_copy "$root/shot.png")" '.hookSpecificOutput.permissionDecision=="deny"'
no_binding
echo 'ok  early denial cannot revive a previous batch'
hinted "$shot"
reset_prompt
check "$(read_copy "$root/b
.png")" '.hookSpecificOutput.permissionDecision=="deny"'
no_binding
echo 'ok  ambiguous image Read cannot revive a previous batch'
reset_prompt
FAKE_SLEEP=2 read_copy "$shot" > "$root/slow-read" & slow_read=$!
i=0
while [ ! -s "$record" ] && [ "$i" -lt 50 ]; do sleep 0.05; i=$((i+1)); done
test "$i" -lt 50
reset_prompt
wait "$slow_read"
no_binding
echo 'ok  a slow Read cannot cross the prompt boundary'

for n in a b c d e f; do
  cp "$shot" "$root/$n.png"
  hinted "$root/$n.png"
done
for failure in fail empty malformed; do
  test -z "$(FAKE_PAGE="$failure" submit '#pixels')"
  test "$(grep -c '^\[Attached image ' "$TMPDIR/prompt")" = 4
  echo "ok  $failure reply leaves the newest four in the queue"
done
check "$(FAKE_PAGE=timeout submit '#pixels')" '.systemMessage | contains("4 could not be shown.") and contains("6 remaining.")'
echo 'ok  all masking timeouts leave the page available'
out=$(submit '#pixels')
check "$out" '(.systemMessage | startswith("cheapturn: showing f.png, e.png, d.png, c.png (4 of 6). Type #pixels again for the next 4. 2 remaining.")) and
  (.hookSpecificOutput.additionalContext | (test("/[a-f]\\.png|#pixels again")|not))'
test "$(grep -c '^\[Attached image ' "$TMPDIR/prompt")" = 4
echo 'ok  newest four listed in order with accurate remaining count'
copy=$(printf '%s' "$out" | jq -er '.hookSpecificOutput.additionalContext | capture("Read (?<path>/[^\\n]*?\\.png)").path')
check "$(read_copy "$copy")" '.hookSpecificOutput.permissionDecision=="allow"'
out=$(submit '#pixels')
check "$out" '(.systemMessage|startswith("cheapturn: showing b.png, a.png\n") and (contains("again")|not))'
test "$(grep -c '^\[Attached image ' "$TMPDIR/prompt")" = 2
no_binding
echo 'ok  masked Read preserves next page, queue is consumed exactly once'
for n in a b c d e f; do hinted "$root/$n.png"; done
out=$(FAKE_PAGE=partial submit '#pixels')
check "$out" '(.systemMessage | startswith("cheapturn: showing f.png, d.png, c.png (3 of 6). 1 could not be shown.") and contains("3 remaining.")) and
  (.hookSpecificOutput.additionalContext | contains("/e.png") | not)'
check "$(submit '#pixels')" '.systemMessage | startswith("cheapturn: showing e.png, b.png, a.png\n")'
no_binding
echo 'ok  partial masking consumes only successes and retries the failed image'
hinted "$root/a.png"
test -z "$(FAKE_PAGE=fail submit '#pixels raw')"
check "$(submit '#pixels raw')" '.systemMessage | startswith("cheapturn: showing a.png")'
no_binding
test ! -e "$CHEAPSHOT_HOME/grants/allow"
echo 'ok  raw request failure keeps the reference and grants no raw access'
for n in a b c d e; do hinted "$root/$n.png"; done
submit '#pixels' >/dev/null
reset_prompt
no_binding
echo 'ok  ordinary prompt discards even a partially consumed queue'
hinted "$root/a.png"
hinted "$root/b.png"
hinted "$root/c.png"
hinted "$root/a.png"
printf changed > "$root/b.png"
check "$(read_copy "$root/b].png")" '.hookSpecificOutput.permissionDecision=="deny"'
out=$(submit '#pixels')
check "$out" '.systemMessage|startswith("cheapturn: showing a.png, c.png\n")'
no_binding
echo 'ok  duplicate and changed entries skipped, valid same-batch hints survive a failed Read'
reset_prompt
read_copy "$root/a.png" >/dev/null & first=$!
read_copy "$root/c.png" >/dev/null & second=$!
wait "$first"; wait "$second"
out=$(submit '#pixels')
check "$out" '.systemMessage | contains("a.png") and contains("c.png")'
no_binding
echo 'ok  parallel Reads in one batch are both retained'

# The person sees a snapshot at save time, before submitting the keyword.
hint_line() {
  response=$(read_copy "$1")
  actual=$(printf '%s' "$response" | jq -er '.systemMessage')
  expected="cheapturn: saved ~981 (96%)  ~37 vs ~1,018 tokens. #pixels to show the agent $2"
  # PR #354 review: the model's copy never names the queued files, only "the image".
  quoted="cheapturn: saved ~981 (96%)  ~37 vs ~1,018 tokens. #pixels to show the agent the image"
  test "$actual" = "$expected" || { echo "FAIL hint: $actual"; exit 1; }
  check "$response" '(.systemMessage | contains("/") | not) and
    (.hookSpecificOutput.permissionDecisionReason | endswith("ask the user to type #pixels. Near the end of your reply to the user, above any closing line their own rules require, put this line, word for word: '"$quoted"'"))'
}
hint_line "$root/a.png" "the image"
hint_line "$root/b.png" "b.png, a.png"
hint_line "$root/c.png" "c.png, b.png +1"
hint_line "$root/a.png" "a.png, c.png +1"
echo 'ok  exact one-image hint, newest two basenames and deduplicated count without paths'
long=1234567890123456789012345678901234567890.png
cp "$shot" "$root/$long"
hint_line "$root/$long" "123456789012345678901234567890123456789…, a.png +2"
echo 'ok  long hint names are limited to 40 characters including the ellipsis'
hidden=$(printf 'left\342\200\250right.png')
cp "$shot" "$root/$hidden"
hint_line "$root/$hidden" "left?right.png, 123456789012345678901234567890123456789… +3"
echo 'ok  Unicode line separators cannot split the hint'
reset_prompt

# Match the large-batch example and exercise the next page with more left.
i=1
while [ "$i" -le 50 ]; do
  cp "$shot" "$root/$i.png"
  hinted "$root/$i.png"
  i=$((i+1))
done
check "$(submit '#pixels')" '.systemMessage | startswith("cheapturn: showing 50.png, 49.png, 48.png, 47.png (4 of 50). Type #pixels again for the next 4. 46 remaining.")'
check "$(submit '#pixels')" '.systemMessage | startswith("cheapturn: showing 46.png, 45.png, 44.png, 43.png (4 of 46). Type #pixels again for the next 4. 42 remaining.")'
reset_prompt
no_binding
echo 'ok  50-image batch pages newest-first and updates the remaining count'
