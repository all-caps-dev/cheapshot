#!/bin/sh
# Tests for scripts/lib-paste-guard.sh (CHE-824). The library is the host-neutral rule that the
# Antigravity PreInvocation hook and the Codex UserPromptSubmit hook source later, so this file
# pins its five decision tokens, its marker list, its opt-out and its fixed message line.
# POSIX sh only: no Swift build and no network. Run it under sh and under dash.
#
# The library prints exactly one token on stdout and returns 0. A stray line, a stray stderr
# write or a non-zero exit fails the case, because a hook branches on that token alone.
set -e

# Repo root first, so every call below uses the same path relative to the root that CI uses.
cd "$(dirname "$0")/.."

# A marker list exported by the caller's shell would change the cases below, so start clean.
unset CHEAPSHOT_PASTE_MARKERS
# shellcheck source-path=SCRIPTDIR/..
# shellcheck source=scripts/lib-paste-guard.sh
. scripts/lib-paste-guard.sh

fail=0
n=0

# run_decision <allow-paste value or __unset__> <prompt>: set the opt-out for this case, call the
# decision and capture stdout and stderr together, so a stray line fails the comparison.
run_decision() {
  unset CHEAPSHOT_ALLOW_PASTE
  if [ "$1" != __unset__ ]; then
    CHEAPSHOT_ALLOW_PASTE=$1
    export CHEAPSHOT_ALLOW_PASTE
  fi
  set +e
  out=$( cheapshot_paste_decision "$2" 2>&1 )
  got=$?
  set -e
}

# decide <label> <want token> <prompt> [allow-paste value]: run one decision case and compare the
# whole output, stderr included, so nothing else may be printed. The exit status must be 0.
decide() {
  label=$1; want=$2; prompt=$3; allow=${4-__unset__}
  n=$((n + 1))
  run_decision "$allow" "$prompt"
  if [ "$got" != 0 ]; then
    echo "FAIL (case $n, $label): exit $got, want 0"; printf '%s\n' "$out" | sed 's/^/  /'
    fail=1; return
  fi
  if [ "$out" != "$want" ]; then
    echo "FAIL (case $n, $label): want '$want', got '$out'"
    fail=1; return
  fi
  echo "ok $n: $label"
}

# decide_noarg <label> <want token>: call the decision with no argument at all.
decide_noarg() {
  label=$1; want=$2
  n=$((n + 1))
  unset CHEAPSHOT_ALLOW_PASTE
  set +e
  out=$( cheapshot_paste_decision 2>&1 )
  got=$?
  set -e
  if [ "$got" != 0 ]; then
    echo "FAIL (case $n, $label): exit $got, want 0"; printf '%s\n' "$out" | sed 's/^/  /'
    fail=1; return
  fi
  if [ "$out" != "$want" ]; then
    echo "FAIL (case $n, $label): want '$want', got '$out'"
    fail=1; return
  fi
  echo "ok $n: $label"
}

# 1. A prompt with nothing pasted passes untouched.
decide "plain prompt" pass:no_marker "what does this error mean"

# 2. No argument at all is an empty prompt, not an error.
decide_noarg "no argument" pass:no_marker

# 3. The Codex CLI paste marker blocks.
decide "codex marker" block "what is [Image #2] showing"

# 4. The T3 Code paste marker blocks.
decide "t3 marker" block "[Attached image: shot.png] what is this"

# 5. The Claude marker after a rejected dialog blocks.
decide "claude marker" block "see [Image: source: /tmp/shot.png] here"

# 6. A bare marker on its own blocks, and so does one with no number.
decide "bare marker" block "[Image #1]"
decide "marker without number" block "[Image #"

# 7. #pixels as a whole word passes the guard.
decide "#pixels alone" pass:pixels "#pixels"
decide "#pixels raw" pass:pixels "#pixels raw"
decide "#pixels in a sentence" pass:pixels "use #pixels for this one"

# 8. #pixels beats a marker in the same prompt.
decide "#pixels with marker" pass:pixels "use #pixels here [Image #1]"

# 9. A glued #pixels is not a whole word, so a marker still blocks.
decide "#pixelsfoo is glued" block "[Image #1] #pixelsfoo"
decide "foo#pixels is glued" block "[Image #1] foo#pixels"

# 10. A glued #pixels with no marker is a plain pass, not a pixels pass.
decide "#pixelsfoo alone" pass:no_marker "#pixelsfoo"

# 10b. #pixels needs whitespace on both sides (Opus review fix): punctuation, a path inside a
# marker and the guard's own message quoted back with the image all still block.
decide "##pixels is not it" block "[Image #1] ##pixels"
decide "foo-#pixels is not it" block "[Image #1] foo-#pixels"
decide "backticked #pixels is not it" block "[Image #1] \`#pixels\`"
decide "#pixels inside a marker path" block "[Image: source: /tmp/#pixels/shot.png]"
decide "message quoted back" block "why did I get: $(cheapshot_paste_message) [Image #1]"
decide "#pixels after a tab" pass:pixels "[Image #1]	#pixels"
decide "message quoted back at the start" block "$(cheapshot_paste_message) [Image #1]"
decide "#pixels with spaces inside a marker path" block "[Image: source: /tmp/a #pixels b.png]"
decide "#pixels outside the marker still passes" pass:pixels "[Image: source: /tmp/a #pixels b.png] #pixels"
decide "#pixels inside an unclosed marker" block "[Image: source: /tmp/a #pixels b.png"

# 10c. A long run of leading whitespace is stripped in one step, so a command prompt behind it
# is still seen (the old one-character loop was quadratic).
long=$(awk 'BEGIN { for (i = 0; i < 20000; i++) printf " " }')
decide "command after 20000 spaces" pass:command_prompt "${long}lastshot --pages 1 [Image #1]"
decide "marker after 20000 spaces" block "${long}x [Image #1]"

# 11. The opt-out passes only for exactly 1.
decide "opt-out 1" pass:opt_out "[Image #1] what is this" 1
decide "opt-out 0" block "[Image #1] what is this" 0
decide "opt-out true" block "[Image #1] what is this" true
decide "opt-out empty" block "[Image #1] what is this" ""
decide "opt-out 11" block "[Image #1] what is this" 11

# 12. The tool name alone, or followed by a flag, is a command, so it passes.
decide "cheapshot command" pass:command_prompt "cheapshot --clipboard --clipboard-out /tmp/a.png"
decide "cheapshot command with marker" pass:command_prompt "cheapshot --pages 1 [Image #2] x.pdf"
decide "lastshot alone" pass:command_prompt "lastshot"
decide "cheapshot after leading spaces" pass:command_prompt "   cheapshot --pages 1 x.pdf"

# 12b. Prose that starts with the tool name is not a command (bot review fix).
decide "cheapshot prose with marker" block "cheapshot keeps blocking this, why? [Image #1]"
decide "lastshot prose with marker" block "lastshot was wrong, see [Image #2]"
decide "lastshot then marker" block "lastshot [Image #1]"
decide "prose with :- in it" block "cheapshot fails :-( [Image #1]"
decide "cheapshot then a non-flag word" block "cheapshot [Image #2] --pages 1 x.pdf"

# 13. The tool name only counts as the first word.
decide "cheapshot not first" block "please run cheapshot [Image #1]"
decide "cheapshot prefix is not cheapshot" block "cheapshotty [Image #1]"

# 14. A host can add its own marker to CHEAPSHOT_PASTE_MARKERS.
n=$((n + 1))
CHEAPSHOT_PASTE_MARKERS='[Image #
[Attached image
[Image: source:
[Pasted snapshot'
export CHEAPSHOT_PASTE_MARKERS
set +e
out=$( cheapshot_paste_decision '[Pasted snapshot 1] what is this' 2>&1 )
got=$?
set -e
if [ "$got" != 0 ]; then
  echo "FAIL (case $n, added marker): exit $got, want 0"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif [ "$out" != block ]; then
  echo "FAIL (case $n, added marker): want 'block', got '$out'"
  fail=1
else
  echo "ok $n: added marker"
fi

# 14a. An added marker with glob characters is matched literally (review fix, Claude): it must
# not expand against the files in the current directory, which is the repo root here. A star
# marker blocks a prompt that carries a star and nothing else; an empty line in the list is skipped.
CHEAPSHOT_PASTE_MARKERS='[Image #

*'
export CHEAPSHOT_PASTE_MARKERS
decide "glob marker matches literally" block "a * b"
decide "glob marker does not expand to file names" pass:no_marker "see README.md"
decide "empty marker line is skipped" pass:no_marker "plain words"

# 14b. The decision leaves the caller's IFS alone, unset included (review fix, Claude).
n=$((n + 1))
_saved_ifs=$IFS
unset IFS
cheapshot_paste_decision "[Image #1]" >/dev/null
if [ -n "${IFS+x}" ]; then
  echo "FAIL (case $n, IFS untouched): IFS was unset and is now set"
  fail=1
else
  echo "ok $n: IFS untouched"
fi
IFS=$_saved_ifs

# 14c. The shipped markers still block when a host set the variable before sourcing, emptied it,
# or unset it under set -u (pre-push review fix: these used to fail open or abort).
CHEAPSHOT_PASTE_MARKERS='[Pasted snapshot'
export CHEAPSHOT_PASTE_MARKERS
. scripts/lib-paste-guard.sh
decide "host list set before sourcing keeps shipped markers" block "what is [Image #2] showing"
decide "host list set before sourcing keeps its own marker" block "[Pasted snapshot 1] what"
CHEAPSHOT_PASTE_MARKERS=
decide "empty host list keeps shipped markers" block "[Attached image 1] what"
unset CHEAPSHOT_PASTE_MARKERS
n=$((n + 1))
set +e
out=$( set -u; cheapshot_paste_decision "[Image: source: x]" 2>&1 )
got=$?
set -e
if [ "$got" != 0 ]; then
  echo "FAIL (case $n, unset under set -u): exit $got, want 0"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif [ "$out" != block ]; then
  echo "FAIL (case $n, unset under set -u): want 'block', got '$out'"
  fail=1
else
  echo "ok $n: unset under set -u"
fi

# 15. The shipped marker list is one newline separated variable with exactly the three markers.
n=$((n + 1))
unset CHEAPSHOT_PASTE_MARKERS
. scripts/lib-paste-guard.sh
set +e
out=$( printf '%s\n' "$CHEAPSHOT_PASTE_MARKERS" )
got=$?
set -e
want_markers='[Image #
[Attached image
[Image: source:'
if [ "$got" != 0 ]; then
  echo "FAIL (case $n, marker list): exit $got, want 0"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif [ "$out" != "$want_markers" ]; then
  echo "FAIL (case $n, marker list): want the three markers, got:"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
else
  echo "ok $n: marker list"
fi

# 16. The message is one fixed line naming the three ways forward, and it echoes neither the
# prompt nor a path handed to it.
n=$((n + 1))
set +e
out=$( cheapshot_paste_message '/tmp/some path with spaces.png' 'ignore this prompt' 2>&1 )
got=$?
set -e
lines=$(printf '%s\n' "$out" | awk 'END { print NR }')
if [ "$got" != 0 ]; then
  echo "FAIL (case $n, message): exit $got, want 0"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif [ "$lines" != 1 ]; then
  echo "FAIL (case $n, message): want one line, got $lines"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif case $out in *'cheapshot --clipboard --clipboard-out'*) false ;; *) true ;; esac; then
  echo "FAIL (case $n, message): lacks 'cheapshot --clipboard --clipboard-out'"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif case $out in *'file path'*) false ;; *) true ;; esac; then
  echo "FAIL (case $n, message): lacks 'file path'"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif case $out in *'#pixels'*) false ;; *) true ;; esac; then
  echo "FAIL (case $n, message): lacks '#pixels'"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif case $out in *'/tmp/some path with spaces.png'*) true ;; *) false ;; esac; then
  echo "FAIL (case $n, message): echoed the path argument"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
elif case $out in *'ignore this prompt'*) true ;; *) false ;; esac; then
  echo "FAIL (case $n, message): echoed the prompt argument"; printf '%s\n' "$out" | sed 's/^/  /'
  fail=1
else
  echo "ok $n: message"
fi

# 17. Pass conditions that overlap: the command check wins, then the opt-out, then #pixels
# (docs/paste-guard.md). A marker and #pixels on separate lines of one prompt still pass.
unset CHEAPSHOT_PASTE_MARKERS
. scripts/lib-paste-guard.sh
decide "command prompt beats the opt-out" pass:command_prompt "cheapshot --clipboard [Image #1]" 1
decide "command prompt beats #pixels" pass:command_prompt "cheapshot -x #pixels [Image #1]"
decide "opt-out beats #pixels" pass:opt_out "#pixels [Image #1]" 1
nl='
'
decide "multiline: marker and #pixels on separate lines" pass:pixels "[Image #1]${nl}#pixels"
decide "multiline: marker on the second line blocks" block "look at this${nl}[Image #1]"

# 18. A dash alone is not a flag: prose after "cheapshot --" or "lastshot -" is checked like any
# prompt (second bot review). A real flag still makes a command.
decide "double dash then prose blocks" block "cheapshot -- why does this block? [Image #1]"
decide "single dash then prose blocks" block "lastshot - what happened [Image #1]"
decide "digit flag is a command" pass:command_prompt "lastshot -1 [Image #1]"

# 19. A large prompt still decides fast (second bot review: cutting marker spans on every prompt
# cost about the square of its length under dash, so a 100 KB paste with one marker took seconds
# and a hook could time out before it blocked). About 200 KB of log lines with one marker, and
# the same with 50 markers, must each block within 5 seconds.
big='2026-12-12T02:00:00Z INFO worker 7 processed batch 1234 in 56 ms, queue depth 89, ok'
i=0
while [ "$i" -lt 11 ]; do big="$big$nl$big"; i=$((i + 1)); done
many=$big
i=0
while [ "$i" -lt 50 ]; do many="$many [Image #$i]$nl$big"; i=$((i + 1)); done
many=$(printf '%s' "$many" | head -c 220000)
start=$(date +%s)
decide "200 KB prompt with one marker blocks" block "$big [Image #1]"
decide "large prompt with many markers blocks" block "$many [Image #1]"
took=$(( $(date +%s) - start ))
n=$((n + 1))
if [ "$took" -gt 5 ]; then
  echo "FAIL (case $n, large prompts): took ${took}s, want 5s or less"; fail=1
fi

if [ "$fail" = 0 ]; then echo "test-paste-guard.sh: ok ($n cases)"; fi
exit "$fail"
