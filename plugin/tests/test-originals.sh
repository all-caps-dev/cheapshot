#!/bin/sh
# CHE-903 #originals: the prompt hook's two steps and the Read hook's one view,
# with a fake binary. Happy path plus the failures that must never send a code
# or an original: wrong code, a failure mid-step-2, a changed file, another
# prompt, a header in front of the keyword.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
hooks="$here/../hooks"
seal_dir="$here"; . "$here/seal.sh"
# CHE-920: read-copies must live outside both /tmp and the hook's TMPDIR.
root=$(mktemp -d /var/tmp/cheapshot-test.XXXXXX)
trap 'rm -rf "${root:?}"' EXIT
export TMPDIR="$root/tmp" CHEAPSHOT_HOME="$root/config" FAKE_LOG="$root/calls" CHEAPSHOT_NO_WARM=1
unset CHEAPSHOT_RULES CHEAPSHOT_NO_PIXELS CHEAPSHOT_PASSTHROUGH CHEAPSHOT_NO_ORIGINALS CHEAPSHOT_STRICT
mkdir "$TMPDIR" "$CHEAPSHOT_HOME" "$root/bin"
cp "$hooks/warm-up.png" "$root/shot.png"
cp "$hooks/warm-up.png" "$root/menu.png"
export FAKE_BIN="$here/fake-bin/cheapshot"
cat > "$root/bin/cheapshot" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"
if [ "$1" = prompt-originals ]; then
  case "${FAKE_ORIG:-}" in old) echo "cheapshot: unknown option $2" >&2; exit 2 ;; fail) exit 1 ;; esac
  if [ "$2" = --list ]; then
    jq -r '.paths[]' | while IFS= read -r p; do
      h=$(shasum -a 256 "$p" | cut -d' ' -f1)
      jq -cn --arg p "$p" --arg h "$h" '{path:$p, sha256:$h, status:"checked",
        tags:[{name:"AWS_KEY",count:1,key:true},{name:"IPV4",count:3,key:false}],
        low_confidence_lines:1, hidden_lines:5}'
    done | jq -cs '{files:.}'
    exit 0
  fi
  # --copy <path> --sha256 <hex> --out <file>
  [ "$(shasum -a 256 "$3" | cut -d' ' -f1)" = "$5" ] || exit 1
  cp "$3" "$7" || exit 1; chmod 600 "$7"; exit 0
fi
case "$*" in --note-passthrough*) exit 0 ;; esac
exec "$FAKE_BIN" "$@"
EOF
chmod +x "$root/bin/cheapshot"; cp "$here/fake-bin/cheapturn" "$root/bin/"
export PATH="$root/bin:$PATH"

start_session() { echo '{"session_id":"s1"}' | sh "$hooks/cheapshot-warm.sh" session; }
submit() {
  jq -cn --arg cwd "$root" --arg p "$1" --arg s "${2:-s1}" '{cwd:$cwd,session_id:$s,prompt:$p}' |
    sh "$hooks/cheapshot-pixels.sh"
}
read_img() {
  jq -cn --arg f "$1" --arg s "${2:-s1}" '{session_id:$s,cwd:"/",tool_name:"Read",tool_input:{file_path:$f}}' |
    sh "$hooks/cheapshot-read.sh" 2>/dev/null
}
check() { [ -n "$1" ] && printf '%s' "$1" | jq -e "$2" >/dev/null || { echo "FAIL $2: $1"; exit 1; }; }
blocked='.decision == "block" and .hookSpecificOutput.suppressOriginalPrompt == true and (.hookSpecificOutput | has("additionalContext") | not)'
code_of() { printf '%s' "$1" | jq -r '.reason | capture("#originals (?<c>[0-9]{4})").c'; }
fresh() { submit 'ordinary' >/dev/null; read_img "$root/shot.png" >/dev/null; read_img "$root/menu.png" >/dev/null; }
is_text() { printf '%s' "$1" | jq -e '.hookSpecificOutput.updatedInput.file_path // "" | endswith("original.png") | not' >/dev/null; }

start_session
fresh

# Step 1: blocked, the model gets nothing, the person sees names and a code.
out=$(submit '#originals')
check "$out" "$blocked"
check "$out" '.reason | contains("shot.png: [AWS_KEY] [IPV4] x3 [LOW_CONFIDENCE] x1 line (at least 5 lines hidden)")
  and contains("menu.png") and contains("This list includes keys or passwords.") and contains("these 2 images")'
code=$(code_of "$out")
case "$code" in [0-9][0-9][0-9][0-9]) ;; *) echo "FAIL no code: $out"; exit 1 ;; esac
if grep -q "$code" "$CHEAPSHOT_HOME/recent/batch.s1"; then echo "FAIL the code is readable in the state file"; exit 1; fi
check "$(read_img "$CHEAPSHOT_HOME/recent/batch.s1")" '.hookSpecificOutput.permissionDecision == "deny"'
check "$(read_img "$CHEAPSHOT_HOME/recent/../recent/batch.s1")" '.hookSpecificOutput.permissionDecision == "deny"'
echo 'ok  step 1 blocks the prompt and shows only the person the list and a code; a Read of the state file is denied'

# The state file's bytes hold no check value for the code, whatever name opens them.
state="$CHEAPSHOT_HOME/recent/batch.s1"
digest=$(printf 's1 %s' "$code" | shasum -a 256 | cut -d' ' -f1)
ln -s "$state" "$root/link.txt"; ln "$state" "$root/hard.txt"
for f in "$state" "$CHEAPSHOT_HOME/Recent/batch.s1" "$root/link.txt" "$root/hard.txt"; do
  [ -e "$f" ] || continue   # a disk that tells letter case apart has no second spelling
  grep -q '"offer"' "$f"
  if grep -q "$digest" "$f"; then echo "FAIL a check value is in $f"; exit 1; fi
done
rm "$root/link.txt" "$root/hard.txt"
echo 'ok  the state file holds no check value, by letter case or by link'

# Wrong code burns the offer; the right code then fails too.
wrong=$(printf '%04d' $(( (1$code + 1) % 10000 )))
check "$(submit "#originals $wrong")" "$blocked"' and (.reason | contains("does not match"))'
check "$(submit "#originals $code")" "$blocked"
echo 'ok  a wrong code cancels the offer'

# An ordinary prompt cancels; a T3-style header in front is an ordinary prompt.
code=$(code_of "$(submit '#originals')")
test -z "$(submit "[T3 Code: the agent in T3 thread x sent this message, not the user.]
#originals $code")"
check "$(submit "#originals $code")" "$blocked"
echo 'ok  another prompt (a header before the keyword included) cancels the offer'

# A failure mid-step-2 still blocks, so a live code never reaches the model.
fresh
code=$(code_of "$(submit '#originals')")
mkdir -p "$root/badperl"; printf '#!/bin/sh\nexit 9\n' > "$root/badperl/perl"; chmod +x "$root/badperl/perl"
out=$(PATH="$root/badperl:$PATH" submit "#originals $code") || { echo "FAIL hook exited non-zero, so Claude Code would ignore the block"; exit 1; }
check "$out" "$blocked"
echo 'ok  a dying state helper in step 2 still blocks the prompt, with exit 0'

# Happy path: the right code lets the prompt through with the paths, then one view each.
fresh
s1=$(submit '#originals'); code=$(code_of "$s1")
out=$(submit "#originals $code")
check "$out" '(has("decision") | not) and (.hookSpecificOutput.additionalContext | contains("shot.png") and contains("menu.png"))
  and (.systemMessage | contains("2 originals once"))'
# Another spelling of the same path: /private/... on macOS, /./ elsewhere (Linux CI).
if [ -d "/private$root" ]; then other="/private$root/shot.png"; else other="$root/./shot.png"; fi
out=$(read_img "$other")
check "$out" '.hookSpecificOutput.permissionDecision == "allow" and (.hookSpecificOutput.updatedInput.file_path | endswith("/original.png"))'
cmp "$root/shot.png" "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.updatedInput.file_path')"
test "$(grep -c '^--note-passthrough originals' "$FAKE_LOG")" = 1
is_text "$(read_img "$root/shot.png")"
echo 'ok  step 2 grants one view per image, another spelling of the path matches, the second Read is text'

# State that changed after cheapshot wrote it, or that cheapshot did not write, holds no approval.
fresh
with_grant=$(jq -c '.grants = [.items[] | {path, hash, at}]' "$state")
printf '%s' "$with_grant" > "$state"
is_text "$(read_img "$root/shot.png")"
echo 'ok  state changed after it was written is not used'
rm "$state"; printf '%s' "$with_grant" > "$state"
is_text "$(read_img "$root/shot.png")"
echo 'ok  state cheapturn did not write is not used'
fresh
code=$(code_of "$(submit '#originals')"); submit "#originals $code" >/dev/null
is_text "$(read_img "$root/shot.png")" && { echo "FAIL a real approval was refused"; exit 1; }
echo 'ok  a real approval still works after that'

# The other session sees no grant; a changed file is not shown and the approval is spent.
is_text "$(read_img "$root/menu.png" s2)"
printf 'x' >> "$root/menu.png"
out=$(read_img "$root/menu.png")
is_text "$out"
test "$(grep -c '^--note-passthrough originals' "$FAKE_LOG")" = 2
echo 'ok  another session gets text; a changed file gets text and no ledger line'

# Off switch, strict mode, old binary.
check "$(CHEAPSHOT_STRICT=1 submit '#originals')" "$blocked"' and (.reason | contains("cheapturn allow"))'
test -z "$(CHEAPSHOT_NO_ORIGINALS=1 submit '#originals')"
fresh
check "$(FAKE_ORIG=old submit '#originals')" "$blocked"' and (.reason | contains("brew upgrade"))'
# A binary older than the plugin gets no session marker; the person is told to update.
check "$(FAKE_NO_SEALED=1 submit '#originals' s3)" "$blocked"' and (.reason | contains("brew upgrade"))'
check "$(submit '#originals' s3)" "$blocked"' and (.reason | contains("no recent image"))'
check "$(FAKE_NO_SEALED=1 submit '#pixels shot.png' s3)" '(has("decision") | not) and (.systemMessage | contains("brew upgrade"))'
test -z "$(submit '#pixels shot.png' s3)"
test -z "$(FAKE_NO_SEALED=1 submit 'ordinary' s3)"
echo 'ok  strict mode, the off switch and an old binary'

# The near miss is an ordinary prompt, with a word to the person.
check "$(submit '#originals please')" '(has("decision") | not) and (.systemMessage | contains("whole message"))'
echo 'ok  #originals with more text is an ordinary prompt'
