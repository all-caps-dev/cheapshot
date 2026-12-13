#!/bin/sh
# Host-neutral paste guard for cheapshot (CHE-824). Source this file, then call
# cheapshot_paste_decision "<prompt>": it prints exactly one token and returns 0, so a host hook
# can branch on the token alone. docs/paste-guard.md carries the rule and its caveat.
#
# Rule: a prompt carrying a pasted-image marker is blocked by default. It passes when the prompt
# has a #pixels word outside the markers, is a cheapshot or lastshot command (the tool name alone,
# or followed by a flag), or CHEAPSHOT_ALLOW_PASTE is exactly 1.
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
# Precedence, widest pass first: a command prompt (cheapshot or lastshot alone, or followed by a
# flag), the opt-out, a #pixels word outside the markers, then the marker list. #pixels only counts with whitespace (or the
# prompt's start or end) on both sides, so #pixelsfoo, foo#pixels, ##pixels, `#pixels` and a
# path such as /tmp/#pixels/shot.png are not it.
cheapshot_paste_decision() {
  _cpg_prompt=${1-}
  _cpg_token=pass:no_marker

  # A command is the tool name alone, or the tool name followed by a flag: skip it, markers and
  # all. Prose that merely starts with the word ("cheapshot keeps blocking this [Image #1]") is
  # not a command and is checked like any prompt (bot review fix: any first word used to count, so
  # prose and the guard's own message quoted back got through). Leading whitespace goes in one
  # expansion, not one character per pass, so a long run of it costs linear time (Opus review fix:
  # the old loop was quadratic and a hook could time out).
  _cpg_lead=${_cpg_prompt%%[![:space:]]*}
  _cpg_rest=${_cpg_prompt#"$_cpg_lead"}
  _cpg_tool=
  case $_cpg_rest in
    cheapshot|cheapshot[[:space:]]*) _cpg_tool=1; _cpg_args=${_cpg_rest#cheapshot} ;;
    lastshot|lastshot[[:space:]]*) _cpg_tool=1; _cpg_args=${_cpg_rest#lastshot} ;;
  esac
  if [ -n "$_cpg_tool" ]; then
    _cpg_lead=${_cpg_args%%[![:space:]]*}
    _cpg_args=${_cpg_args#"$_cpg_lead"}
    # A flag is a dash followed by a letter or digit (-v, --pages); a bare "-" or "--" followed by
    # prose is not one (second bot review: "cheapshot -- why? [Image #1]" used to pass).
    case $_cpg_args in
      '' | -[[:alnum:]]* | --[[:alnum:]]*) _cpg_token=pass:command_prompt ;;
    esac
  fi

  # The opt-out is exact: only 1 turns the guard off, so 0, true, empty or 11 still block.
  if [ "$_cpg_token" = pass:no_marker ] && [ "${CHEAPSHOT_ALLOW_PASTE-}" = 1 ]; then
    _cpg_token=pass:opt_out
  fi

  # #pixels as a whitespace-bounded word: padded so a bare "#pixels" is bounded, and whitespace
  # is required on each side (Opus review fix: any non-word character used to count, so a path
  # inside a marker or the guard's own message quoted back could pass).
  # The marker list is walked once with case alone, to note whether any marker is present.
  # Only when the prompt also has a whitespace-bounded #pixels is every marker span (the marker up
  # to the next ']', or to the end) cut out of a copy of the prompt, so a #pixels inside a marker,
  # such as a path in [Image: source: /tmp/a #pixels b.png], is not the user's word (bot review
  # fix). The cut costs about the square of the prompt length under dash, so it never runs on a
  # prompt without #pixels, which is every prompt that blocks: a large prompt cannot push a block
  # past a hook timeout (second bot review). The list is walked one line at a time with parameter
  # expansion, never by word splitting, so a marker may carry spaces or glob characters (* ? [ ])
  # and is still matched literally, and the caller's IFS and -f setting are never touched.
  # Empty lines are skipped, since an empty marker would match every prompt.
  _cpg_hit=
  _cpg_free=$_cpg_prompt
  _cpg_px=
  case " $_cpg_prompt " in
    *[[:space:]]#pixels[[:space:]]*) _cpg_px=1 ;;
  esac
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
        *"$_cpg_m"*) _cpg_hit=1 ;;
        *) continue ;;
      esac
      [ -n "$_cpg_px" ] || continue
      # Each pass removes one occurrence, so the copy shrinks and the loop ends.
      while :; do
        case $_cpg_free in
          *"$_cpg_m"*) ;;
          *) break ;;
        esac
        _cpg_pre=${_cpg_free%%"$_cpg_m"*}
        _cpg_post=${_cpg_free#*"$_cpg_m"}
        case $_cpg_post in
          *]*) _cpg_post=${_cpg_post#*]} ;;
          *) _cpg_post= ;;
        esac
        _cpg_free="$_cpg_pre $_cpg_post"
      done
    done
  fi

  # #pixels as a whitespace-bounded word in the text outside the markers: padded so a bare
  # "#pixels" is bounded, and whitespace is required on each side (Opus review fix: any non-word
  # character used to count, so the guard's own message quoted back could pass).
  if [ "$_cpg_token" = pass:no_marker ] && [ -n "$_cpg_px" ]; then
    case " $_cpg_free " in
      *[[:space:]]#pixels[[:space:]]*) _cpg_token=pass:pixels ;;
    esac
  fi

  # Any marker from the list blocks.
  if [ "$_cpg_token" = pass:no_marker ] && [ -n "$_cpg_hit" ]; then
    _cpg_token=block
  fi

  printf '%s\n' "$_cpg_token"
  return 0
}

# cheapshot_paste_message
# One fixed line naming the three ways forward. It takes no input and echoes no prompt or path.
# #pixels sits in backticks, which are not whitespace, and the line does not start with the tool
# name, so quoting it back with the image still attached does not pass the guard (Opus and bot
# review fixes).
cheapshot_paste_message() {
  # shellcheck disable=SC2016 # the backticks are literal text, not an expansion
  printf '%s\n' 'Paste guard (cheapshot): the pasted image was not sent to the model. Three ways forward: run cheapshot --clipboard --clipboard-out <path>, paste a file path in the prompt, or add `#pixels` to allow the pixels.'
}
