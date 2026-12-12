#!/bin/sh
# Host-neutral paste guard for cheapshot (CHE-824). Source this file, then call
# cheapshot_paste_decision "<prompt>": it prints exactly one token and returns 0, so a host hook
# can branch on the token alone. docs/paste-guard.md carries the rule and its caveat.
#
# Rule: a prompt carrying a pasted-image marker is blocked by default. It passes when the prompt
# has a #pixels word, starts with cheapshot or lastshot, or CHEAPSHOT_ALLOW_PASTE is exactly 1.
#
# No dependency beyond sh and case patterns, and no Swift build.

# The shipped markers, one per line. The decision always checks these, whatever
# CHEAPSHOT_PASTE_MARKERS holds, so a host that sets, empties or replaces that variable can add
# markers but never drop these (pre-push review fix: a list set before sourcing used to skip them
# and the guard failed open).
_cpg_builtin_markers='[Image #
[Attached image
[Image: source:'

# The host's markers, one per line: append a line before or after sourcing, then the decision
# sees it. A host that hides its own paste marker from hooks adds it here. When the variable is
# unset at source time it starts as the shipped list, so existing readers still see it.
if [ -z "${CHEAPSHOT_PASTE_MARKERS+x}" ]; then
  CHEAPSHOT_PASTE_MARKERS=$_cpg_builtin_markers
fi

# cheapshot_paste_decision <prompt>
# Prints exactly one line: block, pass:no_marker, pass:pixels, pass:opt_out or
# pass:command_prompt. Always returns 0 and writes nothing else.
#
# Precedence, widest pass first: a command prompt (cheapshot or lastshot as the first word), the
# opt-out, a #pixels word, then the marker list. #pixels only counts as a whole word, so
# #pixelsfoo and foo#pixels are not it.
cheapshot_paste_decision() {
  _cpg_prompt=${1-}
  _cpg_token=pass:no_marker

  # A prompt that starts with the tool name is a command, not prose: skip it, markers and all.
  _cpg_rest=$_cpg_prompt
  while :; do
    case $_cpg_rest in
      [[:space:]]*) _cpg_rest=${_cpg_rest#?} ;;
      *) break ;;
    esac
  done
  case $_cpg_rest in
    cheapshot|cheapshot[[:space:]]*|lastshot|lastshot[[:space:]]*)
      _cpg_token=pass:command_prompt ;;
  esac

  # The opt-out is exact: only 1 turns the guard off, so 0, true, empty or 11 still block.
  if [ "$_cpg_token" = pass:no_marker ] && [ "${CHEAPSHOT_ALLOW_PASTE-}" = 1 ]; then
    _cpg_token=pass:opt_out
  fi

  # #pixels as a whole word: padded so a bare "#pixels" is bounded, and the brackets require a
  # non-word character on each side, so a glued #pixels is not a pass.
  if [ "$_cpg_token" = pass:no_marker ]; then
    case " $_cpg_prompt " in
      *[!A-Za-z0-9_]#pixels[!A-Za-z0-9_]*) _cpg_token=pass:pixels ;;
    esac
  fi

  # Any marker from the list blocks. The list is walked one line at a time with parameter
  # expansion, never by word splitting, so a marker may carry spaces or glob characters (* ? [ ])
  # and is still matched literally, and the caller's IFS and -f setting are never touched.
  # Empty lines are skipped, since an empty marker would match every prompt.
  if [ "$_cpg_token" = pass:no_marker ]; then
    _cpg_nl='
'
    # The shipped markers first, then the host's list; ${...-} so a caller under set -u that unset
    # the variable still gets one token (pre-push review fix).
    _cpg_list="$_cpg_builtin_markers$_cpg_nl${CHEAPSHOT_PASTE_MARKERS-}"
    while [ -n "$_cpg_list" ]; do
      _cpg_m=${_cpg_list%%"$_cpg_nl"*}
      case $_cpg_list in
        *"$_cpg_nl"*) _cpg_list=${_cpg_list#*"$_cpg_nl"} ;;
        *) _cpg_list= ;;
      esac
      [ -n "$_cpg_m" ] || continue
      case $_cpg_prompt in
        *"$_cpg_m"*) _cpg_token=block; break ;;
      esac
    done
  fi

  printf '%s\n' "$_cpg_token"
  return 0
}

# cheapshot_paste_message
# One fixed line naming the three ways forward. It takes no input and echoes no prompt or path.
cheapshot_paste_message() {
  printf '%s\n' 'cheapshot paste guard: the pasted image was not sent to the model. Three ways forward: run cheapshot --clipboard --clipboard-out <path>, paste a file path in the prompt, or add #pixels to allow the pixels.'
}
