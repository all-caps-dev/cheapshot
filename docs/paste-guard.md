# Paste guard rule

Written 2026-12-12 for CHE-824. `scripts/lib-paste-guard.sh` is the host-neutral rule that a host
hook sources before it sends a prompt to a model. The Antigravity `PreInvocation` hook (CHE-783)
and the Codex `UserPromptSubmit` hook (CHE-797) will source it once the live paste probe (CHE-800)
shows each host exposes the paste to its hook. This page is the rule and its caveat; wiring it
into a host is a separate card.

## The rule

A prompt that carries a pasted-image marker is blocked by default. A hook that reads `block` shows
`cheapshot_paste_message` and does not send the prompt.

A prompt passes when any of these holds:

1. It contains `#pixels` with whitespace, or the start or end of the prompt, on both sides,
   including `#pixels raw`. `#pixelsfoo`, `foo#pixels`, `##pixels`, a backticked `` `#pixels` ``
   and a path such as `/tmp/#pixels/shot.png` do not pass on their own, and neither does the
   guard's own message quoted back, which shows `#pixels` in backticks. Only text outside the
   markers counts: a `#pixels` inside a marker, such as a path in
   `[Image: source: /tmp/a #pixels b.png]`, is not the user's word. A marker span ends at the
   first `]`, so a path with a `]` before ` #pixels ` (`[Image: source: /tmp/a]b #pixels c.png]`)
   still passes. Marker spans are cut only when the prompt has such a `#pixels` at all, so a
   prompt without it, which is every prompt that blocks, decides in time linear in its length.
2. It is a command: `cheapshot` or `lastshot` alone, or followed by a flag, which is a dash
   followed by a letter or digit (`cheapshot --clipboard ...`, `lastshot -1`). A command is
   skipped, markers and all, so a call such as `cheapshot --pages 1 [Image #1]` still runs when a
   host attaches a marker to it. Prose that only starts with the word, such as
   `cheapshot keeps blocking this [Image #1]`, is checked like any prompt, and so is prose after
   a bare dash, such as `cheapshot -- why? [Image #1]`. Known gap: prose that opens with a word
   shaped like a flag, such as `cheapshot -v is broken [Image #1]`, still reads as a command and
   passes.
3. `CHEAPSHOT_ALLOW_PASTE` is exactly `1`. Any other value, including `0`, `true`, an empty
   string and `11`, leaves the guard on.

A prompt with no marker passes. Precedence is command prompt, then opt-out, then `#pixels`, then
the markers, so `cheapshot --pages 1 [Image #1]` reports `pass:command_prompt` and `#pixels` beats a
marker in the same prompt.

`cheapshot_paste_decision "<prompt>"` prints exactly one of `block`, `pass:no_marker`,
`pass:pixels`, `pass:opt_out` or `pass:command_prompt`, and always returns 0, so a hook branches
on the token alone.

## Markers and hosts

The markers are one newline-separated variable, `CHEAPSHOT_PASTE_MARKERS`, so a host can add its
own without editing the library. The shipped list is:

| Marker | Host that emits it |
|---|---|
| `[Image #` | Codex CLI |
| `[Attached image` | T3 Code |
| `[Image: source:` | Claude Code, after a rejected paste dialog (CS-87) |

To add a marker, append a line to `CHEAPSHOT_PASTE_MARKERS` before or after sourcing the library.
The decision reads the variable at call time. The three shipped markers are always checked as
well, so setting, emptying or unsetting the variable adds markers but never removes these.

## The message

`cheapshot_paste_message` prints one fixed line and takes no input, so a host cannot echo a prompt
or a path into it by accident. The line names the three ways forward: run
`cheapshot --clipboard --clipboard-out <path>`, paste a file path in the prompt, or add `#pixels`
to allow the pixels. It starts with `Paste guard (cheapshot):`, not the tool name, so a user who
quotes it back at the start of the next prompt, image still attached, is still blocked.

## Caveat: hosts that hide pasted images from hooks

Some hosts give their hook only the prompt text, and the pasted image arrives out of band or the
marker never reaches the hook. The guard then sees no marker and passes: it cannot block what it
cannot see, and it never blocks a prompt with no marker. Treat the guard as best effort, not a
guarantee. A host that knows its own marker adds it to `CHEAPSHOT_PASTE_MARKERS`; a host whose
hook receives the image separately should decide from its own signal rather than from the prompt
text. This is why the list is a variable and why the guard never inspects pixels: it decides on
the prompt string alone.

## Tests

`scripts/test-paste-guard.sh` covers every token, every shipped marker, an added marker, glued
`#pixels`, every opt-out value, command prompts, a 200 KB prompt that must block within 5
seconds and the fixed message line. It prints ok or FAIL
per case and exits non-zero on any FAIL.

```
sh scripts/test-paste-guard.sh && dash scripts/test-paste-guard.sh && shellcheck -s sh scripts/lib-paste-guard.sh scripts/test-paste-guard.sh
```
